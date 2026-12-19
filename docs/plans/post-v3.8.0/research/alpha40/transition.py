"""Analytic control: no HAL, real plugin, room or limiter dynamics. Below threshold."""
from math import pi, sin, cos, log10
sr = 96000
fade = round(.035*sr)
def curve(x):
    return .5-.5*cos(pi*max(0,min(1,x)))
def sample(i,hz):
    t = i/sr
    return .25*sin(2*pi*(hz*t if hz else 1000*t+80000*t*t))
def run(mode,delay,hz,reverse):
    progress = 0
    wet_target = False
    longest = quiet = 0
    last = sample(-1-delay,hz)
    jump = power = ref = 0.
    for i in range(fade*2):
        if reverse and i in (1600,2300,3200,3600): wet_target = not wet_target
        progress = max(0,min(fade,progress+(-1 if wet_target else 1)))
        w = 1-progress/fade
        dry,wet = sample(i,hz), sample(i-delay,hz)
        if mode == 'dip':
            # Nonoverlapping 4 ms legs, no instantaneous time-base splice.
            a = curve((w-.5)*.035/.004); b = curve((.5-w)*.035/.004)
        else:
            a = curve(w); b = 1-a
            if mode == 'aligned': dry = wet
        y = a*wet + b*dry
        if abs(i-fade//2) <= 191:
            power += y*y; ref += wet*wet
        quiet = quiet+1 if a+b < .1 else 0
        longest = max(longest,quiet)
        jump = max(jump,abs(y-last)); last = y
    print(mode,delay,hz,int(reverse),round(10*log10(max(1e-30,power/ref)),3),round(jump,6),longest)
    if mode == 'aligned': assert abs(power-ref) < 1e-10
for au in (0,64,1024):
    for hz in (250,1000,8000,0):
        for mode in ('base','aligned','dip'):
            for reverse in (False,True): run(mode,191+au,hz,reverse)
