"""Run from a scratch folder: nice -n 19 blender -b /path/study.blend -t 2 -P /path/ruby.py -- proofs (or a look name)."""
from pathlib import Path
import sys
import bpy
from mathutils import Vector

scene = bpy.context.scene
scene.render.threads_mode = 'FIXED'
scene.render.threads = 2
scene.cycles.device = 'CPU'
tank = bpy.data.objects['Tank']
cache = Path(bpy.path.abspath(tank.modifiers['Mantaflow'].domain_settings.cache_directory))
assert len(list((cache/'mesh').glob('*.bobj.gz'))) == 48
nodes = tank.data.materials[0].node_tree.nodes
shader = nodes.get('Principled BSDF')
absorption = next(n for n in nodes if n.type == 'VOLUME_ABSORPTION')
for obj in list(scene.objects):
    if obj.type == 'LIGHT': bpy.data.objects.remove(obj,do_unlink=True)

def aim(obj,z):
    obj.rotation_euler = (Vector((0,0,z))-obj.location).to_track_quat('-Z','Y').to_euler()

# Raise the camera enough to keep the near wall out of frame.
scene.camera.location = (0,-5.7,1.28)
scene.camera.data.lens = 94
aim(scene.camera,-.015)
scene.world.color = (.026,.001,.003)
scene.cycles.samples = 12
lights = []
for pos,width,height,color in [((-1.7,-.6,1.8),2.1,.46,(1,.82,.71)),((1.6,1.6,1.85),.38,1.7,(1,.55,.44)),((-.25,2.5,1.9),2.6,.24,(1,.013,.024)),((.3,-1.2,2),1.4,1.2,(1,.018,.024))]:
    bpy.ops.object.light_add(type='AREA',location=pos)
    lamp = bpy.context.object
    lamp.data.shape = 'ELLIPSE'
    lamp.data.size, lamp.data.size_y = width,height
    lamp.data.color = color
    aim(lamp,-.32)
    lights.append(lamp.data)

looks = {
    'garnet': (.11,.62,6,(72,58,98,9)),
    'ruby': (.09,.78,3,(126,124,217,27)),
    'ink': (.16,.46,9,(23,46,22,4)),
}

def light(name):
    roughness, transmission, density, power = looks[name]
    shader.inputs['Roughness'].default_value = roughness
    shader.inputs['Transmission Weight'].default_value = transmission
    absorption.inputs['Density'].default_value = density
    for lamp,energy in zip(lights,power): lamp.energy = energy

if sys.argv[-1]=='proofs':
    scene.render.resolution_percentage = 60
    scene.cycles.samples = 6
    for name in looks:
        light(name)
        for f in (6,15,28):
            scene.frame_set(f)
            scene.render.filepath = str(Path.cwd()/f'{name}-{f}.png')
            bpy.ops.render.render(write_still=True)
else:
    light(sys.argv[-1])
    scene.render.filepath = str(Path.cwd()/'frames'/'ruby-')
    bpy.ops.wm.save_as_mainfile(filepath=str(Path.cwd()/'ruby.blend'))
    bpy.ops.render.render(animation=True)
