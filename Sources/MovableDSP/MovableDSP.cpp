#include "MovableDSP.h"
#include "Tracking.h"
#include <Accelerate/Accelerate.h>
#include <atomic>
#include <vector>
#include <cstring>

using namespace movable;
namespace {
using Ears=std::array<Z,2>;
using Frame=std::array<double,C>;
using Pair=std::array<double,2>;
using Spectrum=std::vector<Z>;
constexpr double reference=.8472610190781418;
inline double power(const Ears& q) {return std::norm(q[0])+std::norm(q[1]);}
inline double clamp(double x) {return std::clamp(x,0.,1.);}
inline double sinc(double x) {return std::abs(x)<1e-12?1:std::sin(M_PI*x)/(M_PI*x);}
inline void follow(double& y,double x,double a) {y+=a*(x-y);}
struct Range {int start=0,end=0,lo=0,hi=0; double co=0,hib=0; Pan power{};};
struct Meter {
    static_assert(std::atomic<float>::is_always_lock_free && std::atomic<unsigned>::is_always_lock_free);
    std::atomic<unsigned> seq{0}; std::atomic<float> values[3*R+C]{};
    void publish(const Vec *xyz,const double *energy,const Pan& left,double scale) {
        ++seq;
        for(int i=0;i<R;++i) {
            const auto& u=xyz[i];
            values[3*i]=float(std::atan2(u[0],u[1])*180/M_PI);
            values[3*i+1]=float(std::atan2(u[2],std::hypot(u[0],u[1]))*180/M_PI);
            values[3*i+2]=float(std::sqrt(energy[i])*scale);
        }
        for(int i=0;i<C;++i) values[3*R+i]=float(std::sqrt(left[i])*scale);
        ++seq;
    }
};
}

struct ASMovable {
    int rate,N,H,F,delay,logN;
    double clock,alpha,phase,slow,one,ratio;
    FFTSetupD fft;
    Geometry geo; Range ranges[B]; Band bands[B]; double kernel[B][B]{};
    std::vector<double> win,weights,gp;
    std::vector<Ears> heads,raw,z,rest,full,half,plain,y;
    std::vector<Frame> history;
    std::vector<Pair> direct,ola;
    Spectrum tmp,x,xd;
    std::vector<std::array<Z,C>> remaining;
    int64_t tick=0; int pos=0,valid=0,drained=0; bool running=false,enabled=true,monitor=false;
    double mix=0; Meter meter;
    bool staged=false, pending=false, capture=false;
    int incoming=0, padding=0;
    int64_t completed=0;
    Frame next[1024]; Pair saved[1024], dry[1024];
    double envelope[1024], previous[1024], energy[R]; Vec xyz[R];
    explicit ASMovable(int sr,const float *data,double gain):rate(sr),N(sr<=48000?1024:sr<=96000?2048:4096),
        H(N/4),F(N/2+1),delay(int(std::round(104.*sr/48000))),logN(int(std::log2(N))),
        clock(48000.*H/(256*sr)),alpha(1-std::exp(-H/(sr*.03))),phase(1-std::exp(-H/(sr*.2))),
        slow(1-std::exp(-H/(sr*3.))),one(1-std::exp(-double(H)/sr)),ratio(gain/reference),
        fft(vDSP_create_fftsetupD(logN,kFFTRadix2)),win(N),weights(F*B),gp(D*B),heads(D*F),raw(C*F),
        z(F),rest(F),full(F),half(F),plain(F),y(F),history(N+delay),direct(N),ola(N),tmp(N),x(C*F),xd(C*F),remaining(F) {
        for(auto& u:geo.grid) for(auto& a:u) a=*data++;
        for(auto& u:geo.region) for(auto& a:u) a=*data++;
        for(int i=0;i<N;++i) win[i]=std::sin(M_PI*i/N);
        for(int b=0;b<B;++b) {
            auto& r=ranges[b]; double centre=600*std::exp2(b/3.);
            r.start=r.lo=F; r.co=1-clamp(std::log2(centre/500)); r.hib=smooth(std::log2(centre),std::log2(1800.),std::log2(3000.));
            for(int f=1;f<F;++f) {
                double oct=std::log2(double(f)*sr/N/centre);
                if(oct>=-1./6 && oct<1./6) {r.start=std::min(r.start,f);r.end=f+1;}
                double w=(b==B-1&&oct>0)?1:std::max(0.,1-3*std::abs(oct)); weights[f*B+b]=w;
                if(w>0) {r.lo=std::min(r.lo,f); r.hi=f+1;}
            }
            double sum=0; for(int j=6;j<B;++j) sum+=kernel[b][j]=std::exp(-.5*std::pow((b-j)/1.8,2));
            for(auto& v:kernel[b]) v/=sum;
        }
        // Resample the impulse integral, not the amplitude of a continuous waveform.
        const double step=48000./sr,cut=std::min(1.,1/step);
        std::vector<std::array<double,48>> taps(N); std::vector<int> base(N);
        for(int i=0;i<N;++i) {
            base[i]=int(i*step)-23;
            for(int j=0;j<48;++j) {double d=i*step-base[i]-j; taps[i][j]=step*cut*sinc(cut*d)*sinc(d/24);}
        }
        for(int d=0;d<D;++d) {
            const auto& u=geo.grid[d]; geo.front[d]=.5+.5*smooth(clamp(u[1])*clamp(1-std::abs(u[2])/.8),.4,.85);
            for(int e=0;e<2;++e) {
                for(int i=0;i<N;++i) {
                    double value=0;
                    if(sr==48000) value=i<700?data[2*i+e]:0;
                    else for(int j=std::max(0,-base[i]);j<std::min(48,700-base[i]);++j) value+=data[2*(base[i]+j)+e]*taps[i][j];
                    tmp[i]=value;
                }
                transform(false);
                for(int f=0;f<F;++f) {
                    if(d<C) raw[d*F+f][e]=tmp[f];
                    heads[d*F+f][e]=tmp[f]*std::polar(1.,2*M_PI*f*delay/N);
                }
            }
            data+=1400;
            for(int b=0;b<B;++b) {
                auto& r=ranges[b]; double a=0;
                for(int f=r.start;f<r.end;++f) a+=power(heads[d*F+f]);
                gp[d*B+b]=a/(2*(r.end-r.start)); if(d<C) r.power[d]=gp[d*B+b];
            }
        }
    }
    ~ASMovable(){vDSP_destroy_fftsetupD(fft);}
    void transform(bool inverse) {
        // Split scratch is on the stack; vDSP requires unit-stride split complex.
        double re[4096],im[4096]; DSPDoubleSplitComplex v{re,im};
        for(int i=0;i<N;++i) {re[i]=tmp[i].real();im[i]=tmp[i].imag();}
        vDSP_fft_zipD(fft,&v,1,logN,inverse?FFT_INVERSE:FFT_FORWARD);
        for(int i=0;i<N;++i) tmp[i]={re[i],im[i]};
    }
    void inverse(const std::vector<Ears>& a,int e) {
        for(int f=0;f<F;++f) tmp[f]=a[f][e];
        for(int f=F;f<N;++f) tmp[f]=std::conj(tmp[N-f]);
        transform(true);
    }
    void reset() {
        completed=tick=pos=valid=drained=incoming=padding=0; mix=0; pending=false;
        std::fill_n(previous,H,0.);
        for(auto& b:bands) b=Band{};
        std::fill(history.begin(),history.end(),Frame{});std::fill(direct.begin(),direct.end(),Pair{});std::fill(ola.begin(),ola.end(),Pair{});
        Vec xyz[R]{}; double energy[R]{}; meter.publish(xyz,energy,{},0);
    }
    void analyse(int first,int end) {
        if(!first) std::fill(z.begin(),z.end(),Ears{});
        for(int c=first;c<end;++c) {
            for(int i=0;i<N;++i) tmp[i]=history[delay+i][c];
            transform(false);
            for(int f=0;f<F;++f) for(int e=0;e<2;++e) z[f][e]+=tmp[f]*raw[c*F+f][e];
            for(int i=0;i<N;++i) tmp[i]=history[delay+i][c]*win[i];
            transform(false); std::copy_n(tmp.begin(),F,x.begin()+c*F);
            for(int i=0;i<N;++i) tmp[i]=i<N-drained?history[i][c]*win[i]:0;
            transform(false); std::copy_n(tmp.begin(),F,xd.begin()+c*F);
        }
        if(end<C) return;
        for(int e=0;e<2;++e) {
            inverse(z,e); for(int i=N-H;i<N;++i) direct[i][e]=i<N-H+valid?tmp[i].real()/N:0;
        }
        for(int e=0;e<2;++e) {
            for(int i=0;i<N;++i) tmp[i]=win[i]*direct[i][e];
            transform(false); for(int f=0;f<F;++f) z[f][e]=tmp[f];
        }
    }
    void track(int b) {
        auto& a=bands[b]; auto& r=ranges[b];
        for(int i=0;i<C;++i) for(int j=0;j<=i;++j) {
            double real=0,imag=0;
            for(int f=r.start;f<r.end;++f) {
                auto u=x[i*F+f],v=x[j*F+f];
                real+=u.real()*v.real()+u.imag()*v.imag(); imag+=u.real()*v.imag()-u.imag()*v.real();
            }
            follow(a.cov[i][j],real,alpha);a.cov[j][i]=a.cov[i][j];
            follow(a.re[i][j],real,phase);follow(a.im[i][j],imag,phase);
        }
        // tick zero is the all-zero analysis window before the stream.
        a.estimate(geo,tick,clock,std::floor(tick*clock/2)>std::floor((tick-1)*clock/2));
    }
    void move(int b,Vec *xyz,double *energy) {
        auto& a=bands[b]; const auto& r=ranges[b];
        for(int k=0;k<a.count;++k) {
            auto& v=a.voices[k]; double old=0;
            for(int c=0;c<C;++c) old+=v.p[c]*v.p[c]*r.power[c];
            if(r.co>0) {
                double q=0; int n=0;
                for(int f=r.start;f<r.end;f+=3) for(int e=0;e<2;++e) {
                    Z h=0;for(int c=0;c<C;++c) h+=v.p[c]*raw[c*F+f][e];q+=std::norm(h);++n;
                }
                old+=(q/n-old)*r.co;
            }
            double g=.5*std::log(std::max(old,1e-12)/gp[v.id*B+b]);
            double q=std::clamp(dot(v.p,v.w),.05,1.);
            v.plain=std::exp(std::clamp(.5*std::log((2-q)/q),0.,.34));
            v.gain=v.plain*std::exp(std::clamp(g,-6/8.686,6/8.686));
            v.half=v.plain*std::exp(std::clamp(.5*g,-6/8.686,6/8.686));
            double sum=0;
            for(int f=r.lo;f<r.hi;++f) {
                Z s=0; for(int c=0;c<C;++c) s+=xd[c*F+f]*v.w[c]; s*=weights[f*B+b];
                if(capture) sum+=std::norm(s)*(f==F-1?1:2);
                for(int c=0;c<C;++c) remaining[f][c]-=v.p[c]*s;
                for(int e=0;e<2;++e) {
                    Z h=s*heads[v.id*F+f][e]; full[f][e]+=h*v.gain;half[f][e]+=h*v.half;plain[f][e]+=h*v.plain;
                }
            }
            if(capture) {
                energy[v.zone]+=sum; for(int j=0;j<3;++j) xyz[v.zone][j]+=sum*geo.grid[v.id][j];
            }
        }
    }
    double interpolate(int f,const double *v) const {
        double g=0,w=0; for(int b=0;b<B;++b) {double a=weights[f*B+b];g+=a*v[b];w+=a;}
        return g/std::max(1.,w);
    }
    void tone() {
        double fw[B],g[B],s[B],d[B],lift[B],body=0;
        for(int b=0;b<B;++b) fw[b]=bands[b].fw;
        for(int f=0;f<F;++f) {
            double q=clamp(2*interpolate(f,fw)-1);
            for(int e=0;e<2;++e) {
                Z delta=0;for(int c=0;c<C;++c) delta+=remaining[f][c]*heads[c*F+f][e];
                rest[f][e]=z[f][e]+delta;full[f][e]=full[f][e]*q+half[f][e]*(1-q);
            }
        }
        for(int b=0;b<B;++b) {
            auto& a=bands[b]; auto& r=ranges[b]; double orig=0,nat=0,left=0,mv=0,cr=0,all=0,high=0;
            for(int f=r.start;f<r.end;++f) {
                orig+=power(z[f]);left+=power(rest[f]);mv+=power(full[f]);
                for(int e=0;e<2;++e) {nat+=std::norm(rest[f][e]+plain[f][e]);cr+=std::real(std::conj(rest[f][e])*full[f][e]);}
                for(int c=0;c<C;++c) {double v=2*r.power[c]*std::norm(x[c*F+f]);all+=v;if(c>=7) high+=v;}
            }
            follow(a.total,all,slow);follow(a.high,high,slow);follow(a.original,orig,slow);
            follow(a.z,orig,one);follow(a.target,all,one);follow(a.natural,nat,one);
            follow(a.rest,left,one);follow(a.moved,mv,one);follow(a.cross,cr,one);
            double T=std::min((1-r.co)*a.target+r.co*a.z,std::pow(10.,.1)*std::max(a.z,a.natural));
            double m=a.moved+1e-15,c=a.cross,q=(-c+std::sqrt(std::max(0.,c*c-m*(a.rest-T))))/m;
            g[b]=std::log(std::clamp(q,.5,1.8))*clamp(m/(T+1e-15)/.2)*fw[b]*std::sqrt(1-r.co);
        }
        for(int b=0;b<B;++b) s[b]=.25*g[std::max(0,b-1)]+.5*g[b]+.25*g[std::min(B-1,b+1)];
        for(int f=0;f<F;++f) {
            double gain=std::exp(interpolate(f,s)); for(int e=0;e<2;++e) {full[f][e]*=gain;y[f][e]=rest[f][e]+full[f][e];}
        }
        double eps=1e-15;
        for(int b=0;b<B;++b) {
            auto& a=bands[b];auto& r=ranges[b];double sum=0,mv=0;
            for(int f=r.start;f<r.end;++f) {sum+=power(y[f]);mv+=power(full[f]);}
            follow(a.fused,sum,slow);follow(a.part,mv,slow);eps+=1e-6*a.original;
            d[b]=.5*std::log((a.original+1e-12)/(a.fused+1e-12)); if(b>=3&&b<=5) body+=d[b]/3;
        }
        for(int b=0;b<B;++b) {
            auto& a=bands[b];double balance=0;for(int j=6;j<B;++j) balance+=kernel[b][j]*d[j];
            lift[b]=std::clamp((balance-body)*.5*ranges[b].hib,0.,3/8.686)*clamp(a.part/(a.fused+1e-12)/.2)*clamp(fw[b]*2-1);
        }
        for(int f=0;f<F;++f) {
            double gain=std::exp(interpolate(f,lift));for(int e=0;e<2;++e) y[f][e]=rest[f][e]+gain*full[f][e];
        }
        for(int b=0;b<B;++b) {
            auto& a=bands[b];auto& r=ranges[b];double sum=0;for(int f=r.start;f<r.end;++f) sum+=power(y[f]);
            follow(a.bright,sum,slow);d[b]=.5*std::log((a.original+eps)/(a.bright+eps));
        }
        for(int b=0;b<B;++b) {
            auto& a=bands[b];double balance=0;for(int j=6;j<B;++j) balance+=kernel[b][j]*d[j];
            g[b]=std::clamp(balance*ranges[b].hib,0.,2.5/8.686)*(1-smooth(a.high/(a.total+1e-15),.25,.6));
        }
        for(int f=0;f<F;++f) {
            double gain=std::exp(interpolate(f,g));for(int e=0;e<2;++e) y[f][e]=gain*y[f][e]-z[f][e];
        }
    }
    void beginHop(int first=0) {
        ++tick; analyse(first,C);
        std::fill_n(xyz,R,Vec{});std::fill_n(energy,R,0.);
        std::fill(remaining.begin(),remaining.end(),std::array<Z,C>{});
        std::fill(full.begin(),full.end(),Ears{});std::fill(half.begin(),half.end(),Ears{});std::fill(plain.begin(),plain.end(),Ears{});
    }
    void bandsFor(int first,int end) {
        for(int b=first;b<end;++b) {track(b);move(b,xyz,energy);}
    }
    void finishHop() {
        if(capture && monitor) {
            Pan left{};for(int f=0;f<F;++f) for(int c=0;c<C;++c) left[c]+=std::norm(remaining[f][c]+xd[c*F+f])*(f==0||f==F-1?1:2);
            meter.publish(xyz,energy,left,std::sqrt(2.)/N);
        }
        tone();
        for(int e=0;e<2;++e) {
            inverse(y,e);for(int i=0;i<N;++i) ola[i][e]+=tmp[i].real()*win[i]/(2*N);
        }
        std::memmove(history.data(),history.data()+H,(N+delay-H)*sizeof(Frame));
    }
    // While computing hop k, collect k+1 separately. The completed OLA prefix
    // is read only during k+2, with the envelope from its original output time.
    void advance() {
        if(pending) {
            if(pos==H/4) analyse(0,5);
            else if(pos==H/2) analyse(5,10);
            else if(pos==3*H/4) {beginHop(10);bandsFor(0,10);}
        }
        if(pos!=H) return;
        if(pending) {
            bandsFor(10,B);finishHop();completed=tick;
            std::copy_n(ola.begin(),H,saved);std::copy_n(direct.begin(),H,dry);
        }
        std::copy_n(envelope,H,previous);
        std::copy_n(next,H,history.end()-H);
        valid=incoming;drained=padding;incoming=0;
        shift();capture=monitor;pending=true;pos=0;
    }
    void shift() {
        std::memmove(direct.data(),direct.data()+H,(N-H)*sizeof(Pair));
        std::memmove(ola.data(),ola.data()+H,(N-H)*sizeof(Pair));std::fill(ola.end()-H,ola.end(),Pair{});
    }
    void process(const float *in,float *out,float *before,size_t frames) {
        for(size_t i=0;i<frames;++i) {
            mix+=std::clamp(double(enabled)-mix,-50./rate,50./rate);
            for(int e=0;e<2;++e) {
                // istft discards the first N samples of left padding. Do not emit
                // those negative-time overlap contributions during startup/reset.
                double v=staged ? (completed<4 ? 0 : saved[pos][e]*previous[pos]*ratio) : (tick<4 ? 0 : ola[pos][e]*mix*ratio);
                out[2*i+e]=std::abs(v)>1e-30?float(v):0;
                if(before) before[2*i+e]=float((staged ? (completed ? dry[pos][e] : 0.) : direct[pos][e])*ratio);
            }
            auto& row=staged?next[pos]:history[N+delay-H+pos];
            for(int c=0;c<C;++c) {float v=in?in[i*C+c]:0;row[c]=std::abs(v)<1e6?v:0;}
            if(staged) {
                envelope[pos]=mix;
                if(in) ++incoming;else padding=std::min(N,padding+1);
                ++pos;advance();continue;
            }
            if(in) ++valid; else drained=std::min(N,drained+1);
            if(++pos==H) {
                shift();capture=monitor;beginHop();bandsFor(0,B);finishHop();pos=valid=0;
            }
        }
    }
};

ASMovable *ASMovableCreate(int rate,const float *data,size_t bytes,double gain) {
    if(!data||bytes!=(D*1400+(D+R)*3)*sizeof(float)||!(gain>0&&gain<10)) return nullptr;
    switch(rate) {case 44100:case 48000:case 88200:case 96000:case 176400:case 192000:break;default:return nullptr;}
    return new ASMovable(rate,data,gain);
}
void ASMovableDestroy(ASMovable *p){delete p;}
int ASMovableLatency(const ASMovable *p){return p->N+(p->staged?p->H:0);}
void ASMovableStage(ASMovable *p,bool staged){if(!p->running) p->staged=staged;}
void ASMovableStart(ASMovable *p){p->reset();p->running=true;}
void ASMovableStop(ASMovable *p){p->running=false;p->reset();}
void ASMovableReset(ASMovable *p){p->reset();}
void ASMovableEnable(ASMovable *p,bool on){p->enabled=on;}
void ASMovableMonitor(ASMovable *p,bool on){p->monitor=on;}
void ASMovableProcess(ASMovable *p,const float *in,float *out,float *direct,size_t frames) {
    if(!p->running) {std::fill_n(out,2*frames,0);if(direct) std::fill_n(direct,2*frames,0);return;}
#if defined(__aarch64__)
    auto fpcr=__builtin_arm_rsr64("fpcr");__builtin_arm_wsr64("fpcr",fpcr|(1ULL<<24));
#endif
    p->process(in,out,direct,frames);
#if defined(__aarch64__)
    __builtin_arm_wsr64("fpcr",fpcr);
#endif
}
bool ASMovableRead(const ASMovable *p,ASRegion *regions,float *left) {
    const auto& m=p->meter; unsigned seq=m.seq.load(); if(seq&1) return false;
    ASRegion copy[R]; Pan levels;
    for(int i=0;i<R;++i) copy[i]={m.values[3*i],m.values[3*i+1],m.values[3*i+2]};
    for(int i=0;i<C;++i) levels[i]=m.values[3*R+i];
    if(seq!=m.seq.load()) return false;
    std::copy_n(copy,R,regions);std::copy_n(levels.begin(),C,left);return true;
}
