"""Grade the 540px Cycles sequence in the ruby.py working directory. Pipe BGR24 to ffmpeg at 24 fps."""
import sys
import cv2 as cv
import numpy as np

cv.setNumThreads(1)
y,x = np.mgrid[:540,:540].astype('float32')

def smooth(a):
    z = np.clip(a,0,1)
    return z*z*(3-2*z)

# Roll the far wall and the bright foreground strip into shadow.
water = smooth((y-251)/104)
falloff = (1-smooth((y-409)/119))*(1-.65*((x-270)/270)**2)
black = np.array([8,5,12],np.float32)

def grade(frame):
    src = frame.astype('float32')
    r = src[:,:,2]
    spec = smooth((r-112)/95)
    # Retain the translucent body above the horizon, not just its bright rim.
    sky = 1-smooth((y-239)/18)
    strength = np.maximum(water+(1-water)*spec,sky*.96)
    glow = 19*np.exp(-((y-265)/150)**2-((x-270)/200)**2)
    rgb = src*(.26+.74*strength[...,None])
    rgb[:,:,2] = glow+(.47+.53*spec)*strength*np.maximum(0,r-24*sky)+sky*.34*np.maximum(0,r-28)*(1-spec)
    rgb[:,:,2] -= 18*smooth((y-257)/20)*smooth((86-r)/65)
    rgb += .12*cv.GaussianBlur(src*spec[...,None],(0,0),5)
    return np.clip(black+rgb*falloff[...,None],0,255).astype('uint8')

if __name__ == '__main__':
    for i in range(1,49):
        frame = cv.imread(f'frames/ruby-{i:04d}.png')
        assert frame.shape == (540,540,3)
        sys.stdout.buffer.write(grade(frame).tobytes())
