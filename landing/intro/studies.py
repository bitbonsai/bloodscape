"""Run from landing/intro with numpy, opencv-python-headless, ffmpeg and Bloodshot."""
from pathlib import Path
import shutil, subprocess, tempfile
from concurrent.futures import ThreadPoolExecutor
import cv2 as cv
import numpy as np
from liquid import art, base, floor, glow, smooth, shine, red, render as impact

# Contact frame, horizontal offset, scale. All cuts share the original impact and hold.
cuts = {
    '01-still-water': [(61,0,1)],
    '02-aftershock': [(57,0,1.22)],
    '03-needle': [(87,0,.75)],
    '04-twin-rings': [(51,-83,.82),(77,63,1)],
    '05-crown': [(91,0,1.36)],
    '06-undertow': [],
    '07-skip': [(49,-114,.58),(73,-37,.76),(93,49,.97)],
    '08-last-second': [(143,0,1.08)],
    '09-reverse-tide': [(106,0,.92)],
}
output = Path.home()/'Movies'/'Bloodscape studies'
studio = Path.cwd().parents[2]/'bloodshot'
scale = 1254/640
still = base.copy()
still[760:] = np.clip(floor(0),0,255)
Y,X = np.mgrid[390:640,0:640].astype('float32')
X -= 320
Z = (Y-502)*4.3
cv.setNumThreads(1)

def bead(frame,cx,cy,r,stretch):
    # Teardrop narrows toward its trailing edge. Crop before shading.
    l,b = round((320+cx)*scale),round(cy*scale)
    w,h = int(r*scale)+3,int(r*stretch*scale*1.6)+3
    if b+h<=0: return
    a = frame[max(0,b-h):b+h,l-w:l+w]
    y,x = np.mgrid[max(-b,-h):h,-w:w].astype('float32')
    y /= r*stretch*scale
    x /= r*scale
    d = np.hypot(x/(1+.24*y),y/(1-.32*y))
    spec = glow((x+.48)/.16)*glow((y+.47)/.41)+.69*glow((d-.92)/.07)*glow((x-.64)/.45)
    color = [4,0,26]+red*(.8*glow((d-.87)/.22)+1.58*glow((y-.49+.2*x*x)/.24))[...,None]+shine*spec[...,None]
    a[:] = np.clip(a+(color-a)*smooth((1-d)*r*1.8)[...,None],0,255)

# Extend the unobstructed left shoulder of the final pool behind the letter.
def horizon(x):
    return np.interp(x,np.arange(0,321,20),[428,429,429,429,430,432,434,435,437,441,445,451,458,467,477,489,502]).astype('float32')

# Height field, 4 scene units per cell. Two steps per frame keep the wave stable.
def simulate():
    z,x = np.mgrid[-512:516:4,-512:516:4].astype('float32')
    r = np.hypot(x,z)
    height = -17*glow(r/21)+5*glow((r-26)/11)
    velocity = -2.6*glow(r/19)
    frames = []
    for step in range(202):
        t = step/120
        # The spreading pressure lifts the pool toward the artwork's profile.
        pressure = smooth((312*t-r+5)/133)
        target = pressure*(502-horizon(np.minimum(r,320)))
        target += (15*glow(r/97)*glow((t-.85)/.32)+6*glow((r-258*t+98)/53))*pressure
        lap = cv.Laplacian(height,cv.CV_32F)
        velocity += .21*lap-.009*cv.Laplacian(lap,cv.CV_32F)
        velocity += .0016*(target-height)-.029*velocity+.037*cv.Laplacian(velocity,cv.CV_32F)
        height += velocity
        if step%2==0:
            frames.append(height.copy())
    return frames

def swell(frame,f):
    if f<64: return
    h = waves[f-64]
    x = abs(X)
    edge = horizon(x)
    # Ease the simulated shoulder into the exact contact frame.
    align = float(smooth((f-137)/28))
    height = cv.remap(h,128+X/4,128+Z/4,cv.INTER_CUBIC,borderMode=cv.BORDER_REFLECT)
    crest = (502-height[112:113])*(1-align)+edge*align
    slope = np.gradient(height,axis=1)*(1-align)
    source = np.maximum(157,abs(X+29*slope))
    v = Y-crest
    v += .19*(height-height[112:113])*smooth(v/40)*(1-align)
    side = cv.remap(art,(320-source)*scale,(horizon(source)+v)*scale,cv.INTER_LINEAR,borderMode=cv.BORDER_REFLECT)
    core = 34+51*glow((v-9)/17)+107*glow(v/1.4)+42*glow((v-3)/1.2)
    core += 72*glow((v-1)/2)*glow((X+97+113*slope)/42)
    texture = np.stack((core*.077,core*.025,core),axis=2)
    mask = smooth((x-156)/41)[...,None]
    surface = texture*(1-mask)+side*mask
    opacity = smooth((502-crest)/np.maximum(12,502-edge))
    weight = (opacity+(1-opacity)*align)*smooth((v+3)/3)*(1-smooth((v-30)/57))
    surface = cv.resize(np.clip(surface,0,255).astype('uint8'),(1254,490))
    weight = cv.resize(weight,(1254,490))[...,None]
    frame[764:] = frame[764:]*(1-weight)+surface*weight

waves = simulate()

def shot(name,f):
    frame = still.copy()
    field = np.zeros_like(X)
    points = []
    subtle = name in ('12-swell','13-swell','15-swell')
    hybrid = subtle or name in ('10-first-drop','11-swell')
    for hit,cx,k in ([(64,0,.72 if subtle else 1)] if hybrid else cuts[name]):
        age = (f-hit)/60
        if age < 0:
            u = 1+age/(1.55 if name.startswith('09') else .79)
            if u>0:
                cy = -45+547*u**1.8
                points.append((cx,cy,11*k,1.29+.58*u))
                field -= .8*glow((X-cx)/16)*glow((Y-502)/12)*smooth((u-.83)/.17)
            continue
        radial = np.hypot(X-cx,Z)
        wave = radial-255*age**.79
        field += k*(8*np.cos(wave*.115)*glow((wave+20)/59)*np.exp(-1.22*age)-15*glow(radial/32)*glow(age/.115))
        if name.startswith(('02','03','05','08')):
            peak = 89 if name.startswith('03') else 44
            field += peak*glow(radial/(12 if peak==89 else 28))*glow((age-.29)/.123)
            s = (age-.27)/.54
            if 0<s<1: points.append((cx,502-peak*(1-s)-245*s*(1-s),5*k,1.26))
        if hybrid or name.startswith(('05','08')):
            size = .6*k if hybrid else 1
            theta = np.arctan2(Z,X-cx)
            field += size*(34+11*np.sin(11*theta+1)+7*np.cos(7*theta))*glow((radial/size-29-126*age)/9)*glow((age-.14)/.105)
            for i in range(13):
                s = age/(.32+.14*np.sin(i*17)**2)
                if s<1:
                    points.append((cx+size*(28+96*s)*np.cos(i*2.4),502+size*(9*np.sin(i*2.4)-(210+143*np.cos(i*3))*s*(1-s)),size*(1.6+i%3),.9+abs(1-2*s)))
    if name.startswith(('06','09')):
        t = f/60
        r = np.hypot(X+12*np.sin(t*5),Z)
        phase = r-190*(1.79-t)
        field += 9*np.sin(.107*phase)*glow(phase/95)*smooth(t*2)
        if name.startswith('06'):
            field += 26*glow((X-23*np.sin(4*t))/74)*glow(Z/45)*glow((t-2.27)/.31)*(1+.22*np.sin(.077*X+5*t))
    if name.endswith('-swell'): swell(frame,f)
    if np.any(field):
        # Project displaced water rows from back to front so near crests hide far ones.
        dy,dx = np.gradient(field)
        level = Y-19*dy
        glints = glow((level-467)/4)*glow((X+66*dx+79)/134)+.68*glow((level-546)/3)*glow((X+72*dx-110)/87)
        slope = dx/(1+abs(dy)*.19)
        strip = glow((slope-.34)/.12)+.52*glow((slope+.62)/.09)
        glints += strip*smooth(field/24)*.85
        rgb = red*(.32*np.tanh(abs(dy))+.38*glow((level-467)/13)+.6*glow((slope+.26)/.22)*smooth(field/20))[...,None]+shine*glints[...,None]
        weight = np.minimum(1,abs(field)*.57+abs(dy))*smooth((Y-402)/38)
        dest = np.clip(np.rint(Y-field-390),0,249).astype('int32')
        rows = np.zeros_like(dest)
        np.maximum.at(rows,(dest,np.arange(640)),np.arange(250)[:,None])
        rows = np.maximum.accumulate(rows,axis=0)
        col = np.arange(640)
        following = np.minimum(rows+1,249)
        start = dest[rows,col]
        interp = (Y-390-start)/np.maximum(1,dest[following,col]-start)
        layer = cv.remap(rgb*weight[...,None],X+320,(rows+np.clip(interp,0,1)).astype('float32'),cv.INTER_LINEAR)
        frame[764:] = cv.add(frame[764:],cv.resize(np.clip(layer,0,255).astype('uint8'),(1254,490)))
    if hybrid:
        # Keep the first drop lit against the page black; warm the room on contact.
        light = .12*smooth(f/64)+.88*smooth((f-64)/101)
        highlights = cv.subtract(frame[764:],base[764:])
        frame = cv.convertScaleAbs(frame,alpha=light,beta=12*(1-light))
        water = frame[764:]
        cv.addWeighted(water,1,highlights,.76*(1-light)*smooth(f/60),0,dst=water)
    for args in points: bead(frame,*args)
    return frame

def render(name):
    with tempfile.TemporaryDirectory(dir=Path.cwd()) as temp:
        folder = Path(temp)
        for file in ('intro.json','letter.png','final.png'): shutil.copy(file,folder)
        encoder = subprocess.Popen(['ffmpeg','-loglevel','error','-f','rawvideo','-pix_fmt','bgr24','-s','1254x1254','-r','60','-i','-','-threads','3','-preset','veryfast','-crf','12','-pix_fmt','yuv420p',folder/'pool.mp4'],stdin=subprocess.PIPE)
        tail = cv.VideoCapture('pool.mp4')
        tail.set(cv.CAP_PROP_POS_FRAMES,165)
        for f in range(264):
            if f<165: frame = shot(name,f)
            elif name.endswith('-swell'): frame = impact(f)
            else: frame = tail.read()[1]
            encoder.stdin.write(frame.tobytes())
        encoder.stdin.close()
        if encoder.wait(): raise RuntimeError(name)
        tail.release()
        subprocess.run(['bloodshot','project','render',folder/'intro.json','-o',output/(name+'.mp4')],cwd=studio,check=True)

def review():
    videos = [cv.VideoCapture(str(output/(name+'.mp4'))) for name in cuts]
    posters = [53,75,105,87,99,136,101,149,96]
    grid = np.empty((1440,1440,3),'uint8')
    encoder = subprocess.Popen(['ffmpeg','-y','-loglevel','error','-f','rawvideo','-pix_fmt','bgr24','-s','1440x1440','-r','60','-i','-','-preset','veryfast','-crf','16','-pix_fmt','yuv420p','-movflags','+faststart',output/'00-comparison.mp4'],stdin=subprocess.PIPE)
    for f in range(330):
        for i,(name,video) in enumerate(zip(cuts,videos)):
            ok,frame = video.read()
            assert ok and frame.shape == still.shape, (name,f)
            if f==329: assert cv.PSNR(frame,cv.imread('final.png'))>35
            if f==posters[i]: cv.imwrite(str(output/(name+'.jpg')),cv.resize(frame,(720,720)))
            row,col = divmod(i,3)
            tile = grid[row*480:(row+1)*480,col*480:(col+1)*480]
            cv.resize(frame,(480,480),dst=tile,interpolation=cv.INTER_AREA)
            cv.putText(tile,name.replace('-',' ').upper(),(14,29),cv.FONT_HERSHEY_SIMPLEX,.56,(198,202,255),1,cv.LINE_AA)
        encoder.stdin.write(grid.tobytes())
    encoder.stdin.close()
    if encoder.wait(): raise RuntimeError('comparison')
    shutil.copy('studies.html',output/'index.html')

if __name__ == '__main__':
    output.mkdir(exist_ok=True)
    with ThreadPoolExecutor(3) as threads: list(threads.map(render,cuts))
    review()
