#pragma once
#include <algorithm>
#include <cmath>
#include <complex>
#include <array>
#include <cstdint>

namespace movable {
constexpr int C=11, B=14, R=29, K=12, D=891;
using Z=std::complex<double>;
using Pan=std::array<double,C>;
using Matrix=std::array<Pan,C>;
using Vec=std::array<double,3>;
template<size_t N> inline double dot(const std::array<double,N>& a,const std::array<double,N>& b) {
    double s=0; for(int i=0;i<N;++i) s+=a[i]*b[i]; return s;
}
template<size_t N> inline double unit(std::array<double,N>& a,double epsilon=0) {
    double l=std::sqrt(dot(a,a)); double s=1/(l+epsilon); for(auto &v:a) v*=s; return l;
}
inline double smooth(double x,double lo,double hi) {
    double t=std::clamp((x-lo)/(hi-lo),0.,1.); return t*t*(3-2*t);
}
// Symmetric Jacobi, relative convergence even for near-silent blocks. No LAPACK workspace.
inline double principal(Matrix a,Pan& p) {
    Matrix v{}; double scale=0;
    for(int i=0;i<C;++i) {v[i][i]=1; scale+=std::abs(a[i][i]);}
    for(int sweep=0;sweep<14;++sweep) {
        bool changed=false;
        for(int i=0;i<C;++i) for(int j=i+1;j<C;++j) {
            double x=a[i][j]; if(std::abs(x)<=1e-14*scale) continue;
            changed=true; double t=(a[j][j]-a[i][i])/(2*x);
            t=std::copysign(1.,t)/(std::abs(t)+std::sqrt(1+t*t));
            double c=1/std::sqrt(1+t*t),s=t*c;
            a[i][i]-=t*x; a[j][j]+=t*x; a[i][j]=a[j][i]=0;
            for(int k=0;k<C;++k) {
                double u=v[i][k],w=v[j][k]; v[i][k]=c*u-s*w; v[j][k]=s*u+c*w;
                if(k==i||k==j) continue;
                u=a[i][k]; w=a[j][k]; a[k][i]=a[i][k]=c*u-s*w; a[k][j]=a[j][k]=s*u+c*w;
            }
        }
        if(!changed) break;
    }
    int top=0; for(int i=1;i<C;++i) if(a[i][i]>a[top][top]) top=i;
    p=v[top]; int k=0; for(int i=1;i<C;++i) if(std::abs(p[i])>std::abs(p[k])) k=i;
    if(p[k]<0) for(double& x:p) x=-x;
    return a[top][top];
}
// In-place lower Cholesky. Both systems have positive diagonal regularization.
template<size_t N> struct System {
    double a[N][N]{};
    void factor(int n) {
        for(int i=0;i<n;++i) for(int j=0;j<=i;++j) {
            double x=a[i][j]; for(int k=0;k<j;++k) x-=a[i][k]*a[j][k];
            a[i][j]=i==j?1/std::sqrt(std::max(x,1e-300)):x*a[j][j];
        }
    }
    void solve(double *b,int n) const {
        for(int i=0;i<n;++i) {for(int k=0;k<i;++k) b[i]-=a[i][k]*b[k]; b[i]*=a[i][i];}
        for(int i=n-1;i>=0;--i) {for(int k=i+1;k<n;++k) b[i]-=a[k][i]*b[k]; b[i]*=a[i][i];}
    }
};
struct Geometry {
    Vec grid[D],region[R]; double front[D];
    template<size_t N> static int nearest(const Vec (&set)[N],const Vec& u) {
        double best=-2; int id=0;
        for(int i=0;i<N;++i) {double x=dot(set[i],u); if(x>best) {best=x;id=i;}}
        return id;
    }
};
struct Track {
    Pan pan{}; Vec direction{}; double amount=0; int64_t seen=-1000000000; int id=0;
};
struct Voice { Pan p,w; int id,zone; double share,gain,half,plain; };
struct Band {
    Matrix cov{},re{},im{}; Track zones[R]; Voice voices[K];
    int last=-1,count=0; double level=0,front=0,fw=0;
    double z=0,target=0,natural=0,rest=0,moved=0,cross=0;
    double original=0,fused=0,part=0,bright=0,high=0,total=0;
    void observe(const Geometry& geo,const Pan& p,int64_t t,double clock,bool second) {
        Vec u{},v{};
        for(int i=0;i<C;++i) {
            if(p[i]<-.25||p[i]*p[i]>=.96) return;
            for(int j=0;j<3;++j) {u[j]+=p[i]*p[i]*geo.grid[i][j]; v[j]+=p[i]*geo.grid[i][j];}
        }
        if(unit(u,1e-12)<=.4) return;
        int k=second?Geometry::nearest(geo.region,u):0;
        unit(v,1e-12); for(int j=0;j<3;++j) u[j]+=v[j]; unit(u,1e-12);
        u[2]=std::max(0.,u[2]); unit(u,1e-12);
        if(second) { if(k==last) return; }
        else {
            k=Geometry::nearest(geo.region,u);
            if(last>=0 && dot(geo.region[last],u)>std::cos(std::acos(std::min(1.,dot(geo.region[k],u)))+4*M_PI/180)) k=last;
            last=k;
        }
        auto& z=zones[k]; bool fresh=(t-z.seen)*clock>190;
        double move=1-std::pow(.94,clock),r=fresh?.5:move;
        for(int i=0;i<C;++i) z.pan[i]+=r*(p[i]-z.pan[i]); unit(z.pan);
        for(int j=0;j<3;++j) z.direction[j]=fresh?u[j]:z.direction[j]+move*(u[j]-z.direction[j]);
        unit(z.direction); z.seen=t; z.id=Geometry::nearest(geo.grid,z.direction);
    }
    void estimate(const Geometry& geo,int64_t t,double clock,bool second) {
        double tr=1e-13; for(int i=0;i<C;++i) tr+=cov[i][i];
        level=std::max(level*std::pow(.999,clock),tr); bool audible=tr>level*1e-4;
        Pan p;
        if(audible && principal(cov,p)+1e-14>.6*tr) observe(geo,p,t,clock,false);
        int active[R],n=0; double fresh[R]{};
        for(int i=0;i<R;++i) if((t-zones[i].seen)*clock<95) active[n++]=i;
        std::sort(active,active+n,[&](int a,int b){return zones[a].seen*clock+1000*zones[a].amount>zones[b].seen*clock+1000*zones[b].amount;});
        n=std::min(n,K);
        if(n) {
            System<K> gram; double h[K]{},trace=0; int ids[K];
            for(int i=0;i<n;++i) {
                ids[i]=i; const Pan& a=zones[active[i]].pan;
                for(int j=0;j<=i;++j) {
                    const Pan& b=zones[active[j]].pan; double x=dot(a,b); x*=x;
                    for(int c=0;c<C;++c) x-=a[c]*a[c]*b[c]*b[c];
                    gram.a[i][j]=x;
                }
                trace+=gram.a[i][i];
                for(int j=0;j<C;++j) for(int k=0;k<j;++k) h[i]+=2*a[j]*a[k]*cov[j][k];
            }
            for(int m=n;m>0;--m) {
                System<K> sub; double rhs[K];
                for(int i=0;i<m;++i) {
                    rhs[i]=h[ids[i]]; for(int j=0;j<=i;++j) sub.a[i][j]=gram.a[ids[i]][ids[j]];
                    sub.a[i][i]+=1e-9*trace;
                }
                sub.factor(m); sub.solve(rhs,m); int drop=int(std::min_element(rhs,rhs+m)-rhs);
                if(rhs[drop]>=0) {for(int i=0;i<m;++i) fresh[active[ids[i]]]=rhs[i]; break;}
                for(int i=drop;i+1<m;++i) ids[i]=ids[i+1];
            }
            if(second && audible) {
                Matrix rem=cov; double sum=0;
                for(int k=0;k<n;++k) {
                    int id=active[k]; const auto& a=zones[id].pan;
                    for(int i=0;i<C;++i) for(int j=0;j<C;++j) rem[i][j]-=fresh[id]*a[i]*a[j];
                }
                for(int i=0;i<C;++i) sum+=rem[i][i]=std::max(0.,rem[i][i]);
                if(sum>.08*tr && principal(rem,p)>.6*sum) observe(geo,p,t,clock,true);
            }
        }
        double ks=1-std::exp(-clock*256/48000/.02); n=0;
        for(int i=0;i<R;++i) {
            auto& a=zones[i].amount; a+=ks*(fresh[i]/tr-a); if(a>0) active[n++]=i;
        }
        std::sort(active,active+n,[&](int a,int b){return zones[a].amount>zones[b].amount;});
        count=std::min(n,K); double w=0,s=0;
        System<C> sys;
        for(int k=0;k<count;++k) {
            auto& z=zones[active[k]]; auto& v=voices[k]; v.p=z.pan; v.id=z.id; v.zone=active[k];v.share=z.amount;
            w+=z.amount*geo.front[z.id];s+=z.amount;
            for(int i=0;i<C;++i) {
                v.w[i]=v.p[i]*z.amount*tr;
                for(int j=0;j<=i;++j) sys.a[i][j]+=v.w[i]*v.p[j];
            }
        }
        front+=(1-std::pow(.97,clock))*(w/(s+1e-9)-front); fw=s>0?front:.5;
        if(!count) return;
        for(int i=0;i<C;++i) sys.a[i][i]+=std::max(cov[i][i]-sys.a[i][i],.02*tr)+1e-13;
        sys.factor(C);
        Matrix mag{};
        for(int i=0;i<C;++i) for(int j=0;j<i;++j) mag[i][j]=std::sqrt(re[i][j]*re[i][j]+im[i][j]*im[i][j]);
        for(int k=0;k<count;++k) {
            auto& v=voices[k]; sys.solve(v.w.data(),C); double a=0,b=1e-15;
            for(int i=0;i<C;++i) for(int j=0;j<i;++j) {
                double q=2*std::abs(v.p[i]*v.p[j]); a+=q*std::abs(im[i][j]); b+=q*mag[i][j];
            }
            double gate=std::min(v.share/.03,1.)*(1-smooth(a/b,.25,.5));
            for(auto& x:v.w) x*=gate;
        }
    }
};
}
