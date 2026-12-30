// UpmixRT ca5d08d (MIT, Resources/licenses/UpmixRT.txt), R7 C and R9 D.
#include "UpmixDSP.h"
#include "UpmixRT/SpatialAnalyzer.h"
#include "UpmixRT/AmbisonicEncoder.h"
#include <Accelerate/Accelerate.h>
#include <algorithm>
#include <cmath>
#include <cstring>
#include <vector>

namespace {
using Kernel = std::vector<float>;
constexpr int tile = 64; // deterministic convolution shape even for one-sample callbacks
constexpr float spaciousGain = 1.37080830f, focusedGain = 1.30576764f;


template<size_t N>
double interp(double x, const double (&f)[N], const double (&y)[N]) {
    for (size_t i = 1; i < N; ++i) if (x <= f[i])
        return y[i-1] + (x-f[i-1])/(f[i]-f[i-1])*(y[i]-y[i-1]);
    return y[N-1];
}

// Same linear-amplitude interpolation, real inverse DFT and symmetric Hamming
// window as scipy.signal.firwin2. Construct only at stopped-IO configuration.
template<size_t N>
Kernel design(double rate, int half, const double (&hz)[N], const double (&g)[N]) {
    const int bins = 4*half;
    Kernel taps(2*half+1);
    std::vector<double> sums(half+1);
    for (int k=0;k<=bins;++k) {
        double a=interp(rate*.5*k/bins,hz,g) / bins;
        if (k==0 || k==bins) a*=.5;
        double twice=2*std::cos(M_PI*k/bins), prev=twice*.5, v=1;
        for (int i=0;i<=half;++i) {
            sums[i]+=a*v;
            double next=twice*v-prev; prev=v; v=next;
        }
    }
    for (int i=0;i<=half;++i)
        taps[half-i]=taps[half+i]=float(sums[i]*(.54+.46*std::cos(M_PI*i/half)));
    return taps;
}

struct FIR {
    Kernel history;
    const Kernel *coeff=nullptr;
    void prepare(const Kernel &kernel) {
        coeff=&kernel; history.resize(kernel.size()-1+tile+4);
    }
    void run(const float *x,float *y) {
        size_t n=coeff->size();
        std::copy_n(x,tile,history.data()+n-1);
        // Kernels are symmetric. Positive stride avoids addressing before the buffer.
        vDSP_conv(history.data(),1,coeff->data(),1,y,1,tile,n);
        std::memmove(history.data(),history.data()+tile,(n-1)*sizeof(float));
    }
};

// W X Y Z rows of kDecoder714 (left member of each pair). The right
// member differs only in Y. The four space pairs share two FIRs, so filter
// W/X/Z and Y *before* expanding them. No LFE is instantiated.
struct Row { float w,x,y,z,send; };
constexpr Row pairs[] = {
    {.1593f,-.0116f,.2004f,-.0522f,1.49f}, {.1354f,-.0858f,.1644f,-.0369f,1.44f},
    {.1054f, .1542f,.1344f, .2031f,1.37f}, {.1054f,-.0858f,.1344f, .2031f,1.56f}
};
inline float clean(float x) { return std::abs(x)>1e-25f && std::abs(x)<1e6f ? x : 0; }
}

struct ASUpmix {
    audio_plugin::SpatialAnalyzer analyzer;
    audio_plugin::AmbisonicEncoder encoder;
    const double rate;
    const int capacity, h, extra;
    Kernel kernels[5];
    FIR fir[8];
    float input[7][tile]{}, filtered[8][tile]{};
    std::vector<float> delay;
    int cursor=0, pos=0;
    float focus=0,step;
    bool first=true;

    ASUpmix(double sr,int cap) : rate(sr),capacity(cap),h(int(std::round(sr*128/48000))),
        extra(int(std::round(sr*256/48000))),delay(7*extra),step(1.f/float(.03*sr)) {
        analyzer.prepare(sr);encoder.prepare(sr);
        const double grid[]={0,180,400,750,1050,1400,1800,2700,3200,3600,4400,4500,8000,14000,24000};
        const double eqHz[]={0,1800,3200,4400,8000,14000,24000};
        const double eqDB[]={0,0,1,3.25,3.25,2.75,2.75};
        const double adjust[]={0,0,0,0,0,.35,.35,-.55,-.55,-.5,.45,.45,.45,.45,.45};
        const double front[]={1,1,1.06,1.09,1.25,.9,.9,1.67,1.75,1.70,1.20,1.15,1.10,1.05,1.05};
        const double common[]={.78,.78,.60,.56,.54,.58,.58,.50,.50,.50,.55,.55,.60,.60,.60};
        const double diff[]={1.33,1.33,1.62,1.62,1.15,.88,.86,1.45,1.48,1.48,1.55,1.55,1.55,1.55,1.55};
        double g[4][15];
        for (int i=0;i<15;++i) {
            g[0][i]=std::pow(10.,(interp(grid[i],eqHz,eqDB)+adjust[i])/20.);
            g[1][i]=g[0][i]*front[i];
            g[2][i]=g[0][i]*common[i]*std::pow(10.,-11.45/20);
            g[3][i]=g[0][i]*diff[i]*std::pow(10.,-11.45/20);
        }
        for (int k=0;k<4;++k) kernels[k]=design(sr,h,grid,g[k]);
        const double f[]={0,125,250,500,900,1450,1850,2200,2620,3030,3500,3950,4450,5600,8000,12000,24000};
        double delta[]={0,0,1,1.15,1.15,.95,1.05,1,1.1,3.25,3.4,3.1,.4,.1,0,0,0};
        for (double &v:delta) v=std::pow(10.,v/20)-1;
        kernels[4]=design(sr,extra,f,delta);
        const int map[]={0,0,1,2,2,3,2,4};
        for(int j=0;j<8;++j) fir[j].prepare(kernels[map[j]]);
        // Warm the Accelerate dispatch, not the signal, on the control thread.
        for(int j=0;j<8;++j) fir[j].run(input[0],filtered[j]);
    }
    void reset() {
        analyzer.reset();encoder.reset();cursor=pos=0;first=true;
        for(auto &f:fir) std::fill(f.history.begin(),f.history.end(),0);
        std::fill(delay.begin(),delay.end(),0);
        std::memset(filtered,0,sizeof filtered);
    }
    void advance(float l,float r) {
        float b[4];encoder.encode(l,r,analyzer.process(l,r),b);
        input[0][pos]=.2907f*b[0]+.1884f*b[1]-.0739f*b[3];
        input[1][pos]=.1849f*b[0]-.2426f*b[1]-.1044f*b[3];
        input[2][pos]=.3488f*b[2];
        for(int k=0;k<4;++k) input[3+k][pos]=b[k];
        if (++pos!=tile) return;
        pos=0;
        for(int k=0;k<7;++k) fir[k].run(input[k],filtered[k]);
        fir[7].run(filtered[0],filtered[7]);
        for(int i=0;i<tile;++i) {
            for(int k=0;k<7;++k) std::swap(filtered[k][i],delay[cursor*7+k]);
            if (++cursor==extra) cursor=0;
        }
    }
    void render(const float *left,const float *right,int n,bool focused,float *out) {
        const float target=focused ? 1 : 0;
        if (first) { focus=target;first=false; }
        for(int i=0;i<n;++i) {
            focus+=std::clamp(target-focus,-step,step);
            float gain=spaciousGain+focus*(focusedGain-spaciousGain);
            float m=filtered[0][pos]*gain+filtered[7][pos]*(focusedGain*focus);
            float s=filtered[2][pos]*gain;
            out[i]=clean(m+s);out[capacity+i]=clean(m-s);out[2*capacity+i]=clean(filtered[1][pos]*gain);
            for(int j=0;j<4;++j) {
                auto &p=pairs[j];
                float mid=p.w*filtered[3][pos]+p.x*filtered[4][pos]+p.z*filtered[6][pos];
                float side=p.y*filtered[5][pos];
                out[(3+2*j)*capacity+i]=clean((mid+side)*(gain*p.send));
                out[(4+2*j)*capacity+i]=clean((mid-side)*(gain*p.send));
            }
            advance(clean(left[i]),clean(right[i]));
        }
    }
};

ASUpmix *ASUpmixCreate(double rate,int capacity) { return new ASUpmix(rate,capacity); }
void ASUpmixDestroy(ASUpmix *p) { delete p; }
void ASUpmixReset(ASUpmix *p) { p->reset(); }
int ASUpmixLatency(const ASUpmix *p) { return p->h+p->extra+tile; }
void ASUpmixRender(ASUpmix *p,const float *l,const float *r,int n,bool focused,float *out) {
#if defined(__aarch64__)
    auto fpcr=__builtin_arm_rsr64("fpcr");
    __builtin_arm_wsr64("fpcr",fpcr|(1ULL<<24));
#endif
    p->render(l,r,n,focused,out);
#if defined(__aarch64__)
    __builtin_arm_wsr64("fpcr",fpcr);
#endif
}
double ASUpmixResponse(const ASUpmix *p,int index,double hz) {
    const auto &k=p->kernels[index]; int h=int(k.size()/2);
    double v=k[h]+(index==4?1:0);
    for(int j=1;j<=h;++j) v+=2*k[h+j]*std::cos(2*M_PI*hz*j/p->rate);
    return v;
}
