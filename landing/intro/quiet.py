"""Reframe the Ruby study without re-baking. Output BGR24 at 540x540, 24 fps."""
from pathlib import Path
import sys
import cv2 as cv
import numpy as np

cv.setNumThreads(1)
source = Path.home()/'Movies'/'Bloodscape studies'/'17-ruby'/'plate.mp4'
video = cv.VideoCapture(str(source))
y,x = np.mgrid[:540,:540].astype('float32')

def smooth(t):
    z = np.clip(t,0,1)
    return np.float32(z*z*(3-2*z))

frames = []
for i in range(48):
    ok, frame = video.read()
    assert ok
    frames.append(frame.astype('float32'))

# Keep the distant water continuous while reducing the footprint of the disturbance.
plate = frames[0].copy()
plate[:215] = frames[14][:215]
plate = cv.GaussianBlur(plate,(0,0),12)
ambient = plate*.84 + 2
for i, frame in enumerate(frames):
    # Bring the quiet outer ripples through before the vertical jet develops.
    mix = smooth((i-17)/6)
    if i>=17:
        j, fraction = divmod(i-17,4)
        late = cv.addWeighted(frames[39+j],1-fraction/4,frames[40+j],fraction/4,0)
        outer = smooth((np.hypot(x-270,(y-352)*2.5)-60)/65)[...,None]
        frame = frame*(1-mix)+(plate+.62*(late-plate)*outer)*mix
    size = .56+.14*smooth((i-5)/8)
    center = 352*(1-size)-155*(1-smooth(i/10))
    sx,sy = (x-270)/size+270,(y-center)/size
    delta = cv.remap(frame-plate,sx,sy,cv.INTER_LINEAR)
    mask = smooth((266-abs(sx-270))/65)*smooth((536-sy)/48)
    gain = (.87-.39*smooth((i-6)/6))*(1-smooth((i-36)/11))
    out = ambient+delta*(mask*gain)[...,None]
    sys.stdout.buffer.write(np.clip(out,0,255).astype('uint8').tobytes())
