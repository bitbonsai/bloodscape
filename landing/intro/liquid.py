# uv run --with numpy --with opencv-python-headless liquid.py | ffmpeg -y -f rawvideo -pix_fmt bgr24 -s 1254x1254 -r 60 -i - -crf 12 -pix_fmt yuv420p pool.mp4
# From Bloodshot checkout: bloodshot project render ../bloodscape/landing/intro/intro.json -o master.mp4
# ffmpeg -i master.mp4 -c:v libx264 -crf 17 -movflags +faststart ../bloodscape/landing/bloodscape.mp4
import sys
import cv2 as cv
import numpy as np

art = cv.imread('final.png')
assert art.shape == (1254, 1254, 3)
# Isolate ivory, excluding highlights in the pool.
alpha = np.clip((art[:,:,0].astype(float)-14)/208, 0, 1)
_, labels = cv.connectedComponents((alpha > .8).astype('uint8'))
mask = cv.dilate((labels == labels[400,430]).astype('uint8'),np.ones((3,3),'uint8'))
alpha *= mask
letter = np.full((1254,1254,4), (222,240,252,0), 'uint8')
# The submerged stroke is red in final.png. Complete it only on the airborne layer.
t = np.linspace(0,1,128)[:,None]
def curve(a,b,c,d):
    return (1-t)**3*a+3*(1-t)**2*t*b+3*(1-t)*t*t*c+t**3*d
bowl = np.vstack([
    curve([938,830],[938,997],[792,1076],[600,1076]),
    [365,1076],[420,1040],[587,1040],
    curve([587,1040],[731,1040],[803,953],[803,830])
])
opacity = (255*alpha).astype('uint8')
cv.fillPoly(opacity,[np.rint(bowl*16).astype('int32')],255,cv.LINE_AA,shift=4)
letter[:,:,3] = opacity
cv.imwrite('letter.png',letter)

rng = np.random.default_rng(42)
y,x = np.mgrid[:1254,:1254].astype('float32') / (1254/640)
x -= 320

def smooth(t):
    z = np.clip(t,0,1)
    return z*z*(3-2*z)

def glow(d):
    return np.exp(-d*d)

def mix(a,b,t):
    return a+(b-a)*t[...,None]

sky = np.stack([5+y*.005, 1+0*x, 35+6*y/640+16*glow(x/265)*glow((y-450)/200)],2)
base = sky.astype('uint8')
X,Y = x[760:],y[760:]
r = np.hypot(X,(Y-531)*5.4)
depth = (Y-502)*3.9
dist = np.hypot(X,depth)
angle = np.arctan2(depth,X)
red = np.array([4,3,118],np.float32)
shine = np.array([162,187,255],np.float32)

# Reflect strip lights off the slopes of overlapping capillary waves.
def floor(f):
    t = f/60
    agitation = smooth((t-.18)/1.44)
    phase = dist + 4*np.sin(3*angle+3*t)+2*np.sin(7*angle-t)
    wake = phase - 215*t
    h = np.sin(X*.026+Y*.11+t)+.5*np.sin(X*.047-Y*.19+2*t)
    h += agitation*(5*np.sin(wake*.064)*glow((wake+108)/156)
                   + 2.5*np.sin(wake*.094+angle*2)*glow((wake+240)/125))
    h += 4*smooth((f-112)/36)*glow((dist-54)/15)
    dy,dx = np.gradient(h)
    a = Y+dy*21
    b = X+dx*90
    bands = glow((a-470)/13)+.45*glow((a-548)/18)+.3*glow((a-604)/28)
    lights = glow((b+168)/65)+.68*glow((b-203)/44)
    reflection = bands*(.13+lights)*(.45+.55*agitation)
    spec = glow((a-470)/2.6)*lights + glow((a-545)/2)*glow((b-90)/46)*.55
    rings = glow((dy-.85)/.21)*glow((Y-515)/61)
    color = [6,2,37]+(reflection+.46*rings+.4*glow(X/120)*glow((a-510)/79))[...,None]*red
    color += (spec*(.22+.78*agitation))[...,None]*shine
    return mix(sky[760:],color,smooth((Y-404)/46))

# A rising spherical cap. Reflect studio lights in its moving surface normals.
def bubble(frame,f):
    t = (f-112)/60
    growth = smooth(t/.60)*(1-smooth((f-161)/4))
    if growth < .004: return
    breath = np.sin(t*12)*growth
    w = 45*np.sqrt(growth)*(1-.019*breath)
    height = 63*growth*(1+.028*breath)
    # Circle through the contact line and apex, flattened early in the rise.
    foot = w*(1-.12*growth)
    radius = (foot*foot+height*height)/(2*height)
    cy = 498-height+radius
    area = np.s_[530:1210,290:964]
    bx,by = x[area],y[area]
    region = frame[area]
    p = (bx-3*np.sin(t*6)*growth)/radius
    q = (cy-by)/radius
    p = p*(1+.022*np.sin(q*5-t*8)*growth)+.011*np.sin(q*8+t*4)*growth
    q += growth*(.012*np.sin(6*p+t*6)+.003*np.cos(13*p-t*9))
    d = np.hypot(p,q)
    z = np.sqrt(np.maximum(0,1-d*d))
    # Surface corrugations bend the reflected horizon and break up the softboxes.
    normal = q+.018*np.sin(8*p+4*q+t*7)+.004*np.cos(22*p-17*q+t*8)
    rx,ry,rz = 2*p*z,2*normal*z,2*z*z-1
    def panel(u,v):
        return smooth((1.1-np.abs(u))*6)*smooth((1.12-np.abs(v))*5)
    key = panel((rx+.66)/.32,(ry-.69+.19*rz)/.093)*smooth((rz+.2)*4)
    side = panel((ry-.38)/.34,(rz+.59-.35*ry)/.054)*smooth(rx*4)
    rim = (1-z)**3
    spec = key*(.34+.97*glow((rz-.31)/.28))+side*(.14+.93*glow((ry-.57)/.15))
    spec += .7*rim*glow((p+.46)/.51)+.38*glow((rz+.43-.35*ry)/.016)*glow((ry-.5)/.23)*smooth(rx*4)
    spec += .24*glow((ry-.69+.18*rz)/.18)*glow((rx+.63)/.32)
    spec += .48*glow((ry-.048)/.012)*glow((rx+.69)/.33)*smooth((rz+.5)*3)
    # Transmitted light concentrates along the far wall and bottom of the film.
    arc = q+.39-.38*p*p+.033*np.sin(p*7+t*4)
    transmission = .15+.26*glow((d-.81)/.18)+.65*glow((d-.954)/.042)
    transmission += (1.45*glow(arc/.096)+.86*glow(arc/.29))*glow((p-.27)/.69)
    transmission += .51*glow((q-.84+.53*p*p)/.068)*glow((p+.36)/.5)
    transmission += .47*glow((ry+.19)/.095)*glow((rx-.58)/.4)
    color = np.array([5,1,13],np.float32)+transmission[...,None]*red
    filaments = arc+.014*np.sin(11*p+3*t)+.004*np.cos(31*p-t*9)
    caustic = glow((filaments-.046)/.012)+.37*glow((filaments-.081)/.006)
    color += (caustic*glow((p-.46)/.36))[...,None]*[28,54,112]
    color += spec[...,None]*shine + ((.52+.58*glow((q-.64)/.27))*glow((d-.985)/.009))[...,None]*red
    # Tiny air pockets carried upward through the film.
    for u,v,s in inclusions:
        cx = int(337+(u-.5)*w*3.54)
        yy = int(444-(.55*v+.19*t)*height*1.95+10*np.sin(t*5+u*30))
        if d[yy,cx]>.92 or spec[yy,cx]>.24: continue
        size = 1+int(3*s**6)
        cv.circle(color,(cx,yy),size,(4,1,18),-1)
        cv.ellipse(color,(cx,yy),(size,size),0,28,143,(12,10,148),1)
        cv.circle(color,(cx-1,yy-size+1),0,(112,125,236),-1)
    color = cv.GaussianBlur(color,(5,5),.85)
    # The meniscus wraps around the base; its reflection stretches into the wake.
    radial = np.hypot(bx,(by-498)*4.5)
    lip = radial-foot+2*np.sin(.052*bx+9*t)
    contact = 498+np.sqrt(np.maximum(0,foot*foot-bx*bx))/4.5
    mask = smooth((1-d)*radius/1.1)*smooth((contact-by)/3)
    liquid = region.astype('float32')
    warp = (by-contact)*2.65 + 6*np.sin(by*.34+bx*.031-t*9)+3*np.sin(by*.55+t*8)
    mirror = cv.remap(color,((bx+172+warp*.032)*1.959375).astype('float32'),((contact-warp)*1.959375-530).astype('float32'),cv.INTER_LINEAR)
    reflection = smooth((by-contact)/6)*glow((by-contact)/57)*smooth((w-np.abs(bx))/32)
    liquid = mix(liquid,mirror,.55*reflection)
    liquid = mix(liquid,color,mask)
    ring = glow(lip/11)+.54*glow((lip-23)/5)+.28*glow((lip-55)/6)
    glint = glow((bx+.72*foot)/27)+.86*glow((bx-.84*foot)/19)
    front = smooth((by-490)/9)
    liquid += (front*ring*(.51+.65*glint))[...,None]*red
    liquid += (front*glint*(glow(lip/2)+.55*glow((lip-23)/2)))[...,None]*shine
    fade = smooth((172-np.abs(bx))/22)*smooth((609-by)/26)
    region[:] = np.clip(mix(region.astype('float32'),liquid,fade*smooth(height/14)),0,255)

inclusions = np.random.default_rng(16).random((10,3))
jets = rng.uniform(size=(34,5))
drops = rng.uniform(size=(215,6))
def splash(frame,t):
    # Tapered sheets break into ballistic beads.
    for i,(a,b,c,d,e) in enumerate(jets):
        s = t/(.24+.32*b)
        if s>=1: continue
        sign = (-1)**i
        root = np.array([320+sign*(50+85*c),497+52*d])
        tip = root + [sign*(65+163*a)*s, -(45+140*e)*4*s*(1-s)]
        w = (10+25*b)*(1-s)**2
        k = np.linspace(0,1,24)[:,None]
        curve = root+(tip-root)*k+[0,1]*k*(1-k)*100
        offset = w*(1-k)**2*[1,.25*sign]
        poly = np.vstack((curve-offset,(curve+offset)[::-1]))
        cv.fillPoly(frame,[np.int32(poly*1.959375)],(7,1,100+int(70*c)),cv.LINE_AA)
        cv.polylines(frame,[np.int32((curve-offset*sign)*1.959375)],False,(67,70,249),1,cv.LINE_AA)
    for i,(a,b,c,d,e,g) in enumerate(drops):
        s = (t-.065*g)/(.33+.81*b)
        if not 0<s<1: continue
        sign = (-1)**i
        px = 320+sign*(25+100*e+(40+300*a)*s)
        py = 505+42*g-(40+360*c*c)*4*s*(1-s)
        radius = (.6+5*d**4)*smooth((1-s)*8)
        angle = np.degrees(np.arctan2(-(40+360*c*c)*4*(1-2*s),sign*(40+300*a)))
        center = round(px*1.959375),round(py*1.959375)
        cv.ellipse(frame,center,(round(radius*(2+5*(1-s)**4)),round(radius*1.7)),angle,0,360,(12,6,round(128+110*e)),-1,cv.LINE_AA)
        cv.circle(frame,(center[0]-int(radius*.6), center[1]-int(radius*.7)),int(radius*.42),(128,156,255),-1,cv.LINE_AA)

def render(f):
    if f<165:
        frame = base.copy()
        frame[760:] = np.clip(floor(f),0,255)
        bubble(frame,f)
        return frame
    t = (f-165)/60
    frame = art.copy()
    if t<1.38:
        wave = (r-530*t-56)/21
        dy = (13*np.sin(wave)*glow(wave/3)+6*np.sin(t*29))*np.exp(-3.2*t)*smooth((Y-426)/35)
        # The compressed surface rebounds outward. Leave the ivory stem rigid.
        delay = np.maximum(0,abs(X)-65)/720
        phase = np.maximum(0,t-delay)
        rebound = -19*np.sin(phase*17)*np.exp(-3.9*phase)
        shoulder = 429+50*(X/320)**2+23*(X/320)**6
        dy += rebound*glow((Y-shoulder)/41)*smooth((Y-405)/19)*(1-smooth((t-1.1)/.28))
        frame[760:] = cv.remap(art,(X+320)*1.959375,(Y+dy.astype('float32'))*1.959375,cv.INTER_LINEAR,borderMode=cv.BORDER_REFLECT)
        splash(frame,t+.025)
        shake = 18*np.sin(56*t)*np.exp(-12*t)
        frame = cv.warpAffine(frame,np.float32([[1,0,0],[0,1,shake]]),(1254,1254),borderMode=cv.BORDER_REFLECT)
    return frame

if __name__ == '__main__':
    for f in range(264):
        sys.stdout.buffer.write(render(f).tobytes())
