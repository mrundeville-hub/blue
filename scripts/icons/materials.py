# The grounds of the icons that go with the themes: a material or only a soft light, 1024 px, into the current folder. Run by draw.py.
import numpy as np
from scipy.ndimage import gaussian_filter as G
from PIL import Image
n=1024; Y,X=np.mgrid[0:n,0:n]/n
def noise(seed,s,sy=None):
    m=96; r=np.random.default_rng(seed).normal(0,1,(n//4+2*m,n//4+2*m)); f=G(r,(( sy or s)*n/4,s*n/4))[m:-m,m:-m]; f=(f-f.mean())/f.std()
    return np.asarray(Image.fromarray(f.astype('f4')).resize((n,n),Image.BICUBIC),float)
def fine(seed,s): f=G(np.random.default_rng(seed).normal(0,1,(n,n)),s); return f/f.std()
def hx(h): return np.array([int(h[i:i+2],16) for i in (0,2,4)])/255
def ramp(t,*stops):
    t=np.clip(t,0,1); p=[s[0] for s in stops]; c=np.array([hx(s[1])**2.2 for s in stops]); return np.stack([np.interp(t,p,c[:,k]) for k in range(3)],-1)**(1/2.2)
def light(h,k,az=-120,el=40):
    gy,gx=np.gradient(h*n); a,e=np.radians(az),np.radians(el); N=np.stack([-gx*k,-gy*k,np.ones_like(h)],-1); N/=np.linalg.norm(N,axis=-1,keepdims=True)
    L=np.array([np.cos(e)*np.cos(a),np.cos(e)*np.sin(a),np.sin(e)]); H=L+[0,0,1]; H/=np.linalg.norm(H); return np.clip(N@L,0,1),np.clip(N@H,0,1)
def out(name,c,grain=.006,seed=9): c=c+(fine(seed,.6)*grain)[...,None]; Image.fromarray((np.clip(c,0,1)*255).astype('u1')).save(f'ground-{name}.png')
def add(c,m,col): return 1-(1-np.clip(c,0,1))*(1-np.clip(m,0,1)[...,None]*hx(col))
ss=lambda a,b,x: (lambda t:t*t*(3-2*t))(np.clip((x-a)/(b-a),0,1))
ss = lambda a, b, x: (lambda t: t * t * (3 - 2 * t))(np.clip((x - a) / (b - a), 0, 1))
def glow(x,y,r): return np.exp(-((X-x)**2+(Y-y)**2)/r**2)
def opal():     # opal: white until it takes a colour
    t=.5*noise(41,.20)+.35*noise(42,.10)+2.2*X+1.3*Y; h=.016*noise(43,.13); d,s=light(h,1.3,-130,50); irr=np.stack([.5+.5*np.cos(2*np.pi*(t*.55+q)) for q in (0,.33,.67)],-1)
    c=1-.20*irr*(.35+.65*ss(.15,1.1,X*.8+Y*.5))[...,None]; out('opal',add(c*(.80+.26*d)[...,None],s**30*.5,'FFFFFF'),.004)

def mist():     # reeded glass, something blue moves behind it
    k=11; p=(X*k)%1-.5; xr=(np.floor(X*k)+.5)/k-p*.20; m=lambda cx,cy,rx,ry: np.exp(-(((xr-cx)/rx)**2+((Y-cy)/ry)**2)); v=.95*m(.72,.80,.34,.36)+.55*m(.18,.28,.26,.24)
    c=ramp(v,(0,'F3F8FB'),(.35,'C5DEEC'),(.7,'86B4D2'),(1,'4F87B4')); e=np.abs(p)*2; c=c*(1-.13*ss(.80,1,e))[...,None]; out('mist',add(c,np.exp(-((p+.26)/.07)**2)*.38,'FFFFFF'),.005)
def graphite(): out('graphite',ramp(.12+.62*glow(.18,-.10,.85),(0,'131417'),(.5,'33363C'),(1,'5C616B')),.003)
def sand():   # the word pressed into smooth sand
    m=np.asarray(Image.open('mask.png'),float)/255; h=-.026*G(m,3.0)+.006*(G(m,13)-G(m,4))*(1-m)+.012*noise(13,.3)+.00012*fine(3,1.6); d,s=light(h,1.0,-128,36); ao=1-.62*G(m,5)*m
    c=ramp(d*1.12*ao,(0,'6A4023'),(.35,'B27E50'),(.68,'E3BF93'),(1,'FFF3DC')); out('sand',c,.030)
def forest(): out('forest',ramp(.10+.66*glow(.18,-.10,.90),(0,'06201A'),(.5,'14463A'),(1,'2F7F66')),.003)
def sea():      # deep water from above: fine swell, the sun on it only in one place
    yy=Y+.012*noise(22,.12); h=sum(a*np.sin((X*np.cos(t)+yy*np.sin(t))*f+q+1.1*noise(20+i,.10)) for i,(a,t,f,q) in enumerate([(.0060,1.35,24,0),(.0040,1.80,43,1),(.0022,1.10,71,2),(.0012,1.62,118,4),(.0007,1.3,190,5)])); d,s=light(h,1.25,-95,40)
    sun=np.exp(-((X-.80)/.34)**2-((Y-.10)/.26)**2); c=ramp(d*.80+.22*(1-Y)-.12+.12*sun,(0,'000E33'),(.45,'00298F'),(.8,'0B55AE'),(1,'3FA0CC')); out('sea',add(c,s**45*(.05+1.0*sun),'E6F8FF'),.004)
def dusk(): out('dusk',ramp(Y+.10*(X-.5)**2,(0,'33275C'),(.38,'7A4A8C'),(.72,'D9798C'),(1,'FBB88C')),.003)
def rose(): out('rose',ramp(1-.80*glow(1.0,1.15,.95),(0,'E79FB3'),(.5,'F3C6D1'),(1,'FCEBEF')),.002)
def orbit():    # the edge of a planet before the sun comes up
    d=np.hypot(X-.40,Y-1.62)-.90; w=np.exp(-((X-.74)/.34)**2); c=ramp(Y,(0,'05060F'),(1,'151238')); o=ss(-.0015,.0015,d)
    c=add(c,o*np.exp(-np.maximum(d,0)/.085)*(.12+.60*w),'5A5CFF'); c=add(c,o*np.exp(-np.maximum(d,0)/.022)*(.15+.9*w),'B9B4FF'); c=c*o[...,None]+(1-o)[...,None]*hx('04040B'); out('orbit',add(c,np.exp(-(d/.0035)**2)*(.2+w),'FFFFFF'),.006)
for f in (opal, mist, graphite, sand, forest, sea, dusk, rose, orbit): f()
