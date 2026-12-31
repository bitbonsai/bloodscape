"""Run after studies.render('15-swell'). Create web and circular review cuts."""
from pathlib import Path
import subprocess, tempfile
import cv2 as cv
import numpy as np
from studies import output, smooth, art

# Ivory spans 876 source pixels. Fit it to half the badge diameter.
shrink = 1-627/876
y,x = np.mgrid[:1254,:1254].astype('float32')-626.5
radius = np.hypot(x,y)
def pullback(frame,p):
    if p<=0: return frame
    u = x/(1-shrink*p)-25*p
    v = y/(1-shrink*p)+12.7*p
    # Keep the letter rigid; stretch the outer shoulders of the pool.
    extra = np.maximum(0,abs(u)-375)
    u = np.sign(u)*(np.minimum(375,abs(u))+extra*251/(251+275*p))
    plate = cv.remap(frame,u+626.5,v+626.5,cv.INTER_CUBIC,borderMode=cv.BORDER_REPLICATE)
    fade = 1-.64*smooth((abs(v)-567)/306)
    return (plate*fade[...,None]).astype('uint8')

# Filtered air, short pressure pulses and scattered wet impacts. No music.
def sound():
    rng = np.random.default_rng(109)
    rate = 48000
    t = np.arange(int(rate*5.5))/rate
    def air(cut):
        n = np.fft.rfft(rng.normal(size=len(t)))
        freq = np.fft.rfftfreq(len(t),1/rate)
        n *= np.exp(-(freq/cut)**2)*(1-np.exp(-(freq/42)**2))
        noise = np.fft.irfft(n)
        return noise/noise.std()
    bed = .022*air(165)*smooth(t/.45)*smooth((5.5-t)/1.9)
    bed += .034*air(390)*np.exp(-((t-2.69)/.22)**2)
    # Short contact noise, then the rising pitch of trapped air as the cavity closes.
    drop = np.maximum(0,t-64/60)
    bed += .055*air(5200)*smooth(drop/.001)*np.exp(-drop/.012)
    for delay,hz,gain,life in [(.008,570,.19,.026),(.039,1230,.046,.014),(.103,1840,.019,.009)]:
        a = np.maximum(0,drop-delay)
        phase = 2*np.pi*hz*(1.67*a-.67*life*(1-np.exp(-a/life)))
        bed += gain*np.sin(phase)*smooth(a/.002)*np.exp(-a/life)

    # 108 Hz attack falls to 36 Hz. Keep the overtones for small speakers.
    s = np.maximum(0,t-165/60)
    phase = 2*np.pi*36*(s+.09*(1-np.exp(-s/.045)))
    body = np.sin(phase)+.39*np.sin(2*phase)+.23*np.sin(3*phase)
    bed += body*smooth(s/.004)*(.79*np.exp(-s/.31)+.39*np.exp(-s/1.04))
    bed += smooth(s/.003)*(.19*air(640)*np.exp(-s/.092)+.08*air(4400)*np.exp(-s/.085))
    for delay in rng.uniform(.03,.54,20):
        a = np.maximum(0,s-delay)
        bed += .042*np.sin(2*np.pi*rng.uniform(320,1250)*a*(1+4*a))*np.exp(-a/.016)
    bed = np.tanh(bed)*smooth((5.5-t)/.55)
    return np.int16(bed*(26500/np.max(abs(bed))))

if __name__ == '__main__':
    cv.imwrite('badge.webp',pullback(art,1),[cv.IMWRITE_WEBP_QUALITY,96])
    video = cv.VideoCapture(str(output/'15-swell.mp4'))
    with tempfile.TemporaryDirectory() as temp:
        pcm = Path(temp)/'foley.pcm'
        sound().tofile(pcm)
        def encode(path):
            return subprocess.Popen(['ffmpeg','-loglevel','error','-y','-f','rawvideo','-pix_fmt','bgr24','-s','1254x1254','-r','60','-i','-','-f','s16le','-ar','48000','-ac','1','-i',pcm,'-c:v','libx264','-preset','fast','-crf','16','-pix_fmt','yuv420p','-c:a','aac','-b:a','160k','-movflags','+faststart',path],stdin=subprocess.PIPE)
        web = encode('../bloodscape.mp4')
        review = encode(output/'15-fluid.mp4')
        for f in range(330):
            ok,frame = video.read()
            assert ok
            u = np.clip((f/60-3.04)/1.41,0,1)
            p = u**3*(10-15*u+6*u*u)
            frame = pullback(frame,float(p))
            web.stdin.write(frame.tobytes())
            if p>0:
                mask = np.clip(888-261*p-radius,0,1)[...,None]
                frame = (frame*mask+12*(1-mask)).astype('uint8')
            review.stdin.write(frame.tobytes())
        for proc in (web,review):
            proc.stdin.close()
            if proc.wait(): raise RuntimeError('encode failed')
