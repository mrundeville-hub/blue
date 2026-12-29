# Draws Resources/themes, what lies behind the tabs in the themes of Settings → Appearance: 1600x1000 points, the sidebar is the first 230.
# They must stay quiet: the test sidebarWordsRead measures the words on them. Needs Python with numpy, scipy and pillow.
import os, subprocess, tempfile, numpy as np
from scipy.ndimage import gaussian_filter as G
from PIL import Image
OUT=os.path.dirname(os.path.abspath(__file__))+'/../Resources/themes'; K=1.25; W,H=int(1600*K),int(1000*K); Y,X=np.mgrid[0:H,0:W]/K; ss=lambda a,b,x:(lambda t:t*t*(3-2*t))(np.clip((x-a)/(b-a),0,1))
def hx(h): return np.array([int(h[i:i+2],16) for i in (0,2,4)])/255
def ramp(t,*st): t=np.clip(t,0,1); return np.stack([np.interp(t,[s[0] for s in st],[hx(s[1])[k] for s in st]) for k in range(3)],-1)
def noise(seed,sx,sy=None):  # smooth, sizes in points
    q=8; r=np.random.default_rng(seed).normal(0,1,(H//q+80,W//q+80)); f=G(r,((sy or sx)*K/q,sx*K/q),mode='wrap')[40:-40,40:-40]; f=(f-f.mean())/f.std(); return np.asarray(Image.fromarray(f.astype('f4')).resize((W,H),Image.BICUBIC),float)
def lum(c,m): return c*(1+m[...,None])                       # darker or lighter, the colour stays
def mix(c,m,h): m=m[...,None]; return c*(1-m)+hx(h)*m
def light(h,k,az,el):
    gy,gx=np.gradient(h*K); n=1/np.sqrt((gx*k)**2+(gy*k)**2+1); a,e=np.radians(az),np.radians(el); return (-gx*k*np.cos(e)*np.cos(a)-gy*k*np.cos(e)*np.sin(a)+np.sin(e))*n-np.sin(e)
def fit(c,lo,hi):   # lightness kept between two values, gently, so that the words read everywhere
    l=np.clip(c,0,1)**2.2@[.2126,.7152,.0722]; t=l
    if hi<1: k=hi*.6; t=np.where(l>k,k+(hi-k)*(1-np.exp(-(l-k)/(hi-k))),l)
    if lo>0: k=lo*1.25; t=np.where(l<k,lo+(k-lo)*np.exp((l-k)/(k-lo)),l)
    return c*((t/np.maximum(l,1e-6))**(1/2.2))[...,None]
def out(name,c,lo=0,hi=1):
    c=fit(c,lo,hi)
    p=tempfile.gettempdir()+f'/theme-{name}.png'; Image.fromarray((np.clip(c+np.random.default_rng(1).uniform(-.5,.5,(H,W,1))/255,0,1)*255+.5).astype('u1')).save(p)
    subprocess.run(['sips','-s','format','heic','-s','formatOptions','75',p,'--out',f'{OUT}/{name}.heic'],check=True,stdout=subprocess.DEVNULL); os.remove(p)
def mist():
    p=(X/46)%1; xr=(np.floor(X/46)+.5)*46-(p-.5)*70; b=lambda x,y,r:np.exp(-((xr-x)/r)**2-((Y-y)/(r*1.3))**2); v=.9*b(210,760,210)+.6*b(20,300,170)+.8*b(900,900,420)+.6*b(1500,200,360)
    c=ramp(v,(0,'D4F0FF'),(.5,'8CC8EE'),(1,'3F90CC')); c=lum(c,-.22*ss(.82,1,p)); out('mist',mix(c,.75*np.exp(-((p-.2)/.10)**2),'FFFFFF'))
def paper():
    f=noise(3,1.6,1.6)*.5+noise(4,9,1.4)*.35+noise(5,1.4,8)*.35; r=.5*noise(6,130); c=np.ones((H,W,3))*hx('F1EBDF'); out('paper',lum(c,.0065*f+.010*r+.022*(.5-Y/1000)))
def graphite():
    out('graphite',ramp(.25+.75*np.exp(-((X-60)**2+(Y-1040)**2)/520**2),(0,'2B2D32'),(1,'43474F')),hi=.054)
def sand():
    out('sand',lum(ramp(Y/1000,(0,'E7D4B5'),(1,'DDBF9A')),.005*noise(7,.9)))
def forest():
    out('forest',mix(ramp(Y/1000,(0,'1C4234'),(1,'102B25')),.34*np.exp(-((X-60)**2+(Y-1040)**2)/520**2),'4E9A7C'),hi=.054)
def sea():
    y=Y+6*noise(22,120); z=.45+.55*Y/1000; h=sum(a*np.sin((X*np.cos(t)+y*np.sin(t))*f+p+1.1*noise(20+i,95)) for i,(a,t,f,p) in enumerate([(5,1.35,.030,0),(3.2,1.80,.054,1),(1.7,1.10,.090,2),(.9,1.62,.150,4)])); d=light(h,.9,-95,42)
    c=ramp(Y/1000,(0,'002FA7'),(1,'0A4A64')); c=mix(c,np.clip(d,0,1)*z*.42,'6FB6E6'); out('sea',lum(c,-np.clip(-d,0,1)*z*.75),hi=.056)
def dusk():
    out('dusk',ramp(Y/1000,(0,'CFA0CB'),(.5,'E5A8B2'),(1,'FBC8A4')),lo=.385)
def rose():
    out('rose',mix(np.ones((H,W,3))*hx('F5DBE2'),.75*np.exp(-((X-60)**2+(Y-1040)**2)/560**2),'E9AFC0'))
def night():
    d=np.hypot(X-90,(Y-2290))-1400+.0*X; w=np.exp(-((X-330)/420)**2); c=ramp(Y/1000,(0,'12163A'),(.6,'1D1A48'),(1,'3A1F54')); o=ss(-.8,.8,d); e=np.maximum(d,0); c=mix(c,np.exp(-e/120)*(.10+.30*w),'6A62E8'); c=mix(c,np.exp(-e/26)*(.08+.34*w),'A79BFF')
    c=c*o[...,None]+(1-o)[...,None]*hx('0C0D22'); out('night',mix(fit(c,0,.038),np.exp(-(d/1.1)**2)*(.12+.20*w),'DAD6FF'))   # the edge is thinner than any letter
for f in (mist,paper,graphite,sand,forest,sea,dusk,rose,night): f()
