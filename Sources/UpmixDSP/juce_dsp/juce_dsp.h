#pragma once
// Local, independent API adapter, not JUCE. Only the second-order IIR operations
// needed by UpmixRT are implemented. Prewarped bilinear transform, TDF-II.
#include <cmath>
namespace juce::dsp::IIR {
template<class T> struct Coefficients {
    T b0{}, b1{}, b2{}, a1{}, a2{};
    static Coefficients makeLowPass(double fs, T f, T q = T(0.7071067811865475244)) {
        const T u = T(1) / std::tan(T(3.14159265358979323846) * f / T(fs));
        return design(u, q, T(1));
    }
    static Coefficients makeHighPass(double fs, T f, T q) {
        const T u = std::tan(T(3.14159265358979323846) * f / T(fs));
        return design(u, q, T(-1));
    }
private:
    static Coefficients design(T u, T q, T sign) {
        const T square = u*u, damp = u/q;
        const T b = T(1)/(T(1) + damp + square);
        return {b, sign*2*b, b, sign*2*b*(T(1)-square), b*(T(1)-damp+square)};
    }
};
template<class T> class Filter {
    T d1{}, d2{};
public:
    Coefficients<T> coefficients;
    void reset() { d1=d2=T(0); }
    T processSample(T x) {
        const auto &c = coefficients;
        const T y = c.b0*x + d1;
        d1 = c.b1*x - c.a1*y + d2;
        d2 = c.b2*x - c.a2*y;
        return y;
    }
};
}
