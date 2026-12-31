"""From a scratch directory: nice -n 19 blender -b -t 2 --python-exit-code 1 -P /path/manta.py -- bake, then repeat with render."""
from pathlib import Path
import sys, time
import bpy
from mathutils import Vector

start = time.monotonic()
root = Path.cwd()
scene = bpy.context.scene

def record(event):
    with open('timing.log','a') as log:
        print(event, round(time.monotonic()-start,2),file=log)

def box(name, location, size):
    bpy.ops.mesh.primitive_cube_add(size=1,location=location)
    obj = bpy.context.object
    obj.name = name
    obj.dimensions = size
    bpy.ops.object.transform_apply(location=False,rotation=False,scale=True)
    return obj

def liquid(obj):
    obj.hide_render = True
    mod = obj.modifiers.new('Initial water','FLUID')
    mod.fluid_type = 'FLOW'
    flow = mod.flow_settings
    flow.flow_type = 'LIQUID'
    flow.flow_behavior = 'GEOMETRY'
    flow.surface_distance = 0
    return flow

if sys.argv[-1]=='bake':
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.frame_end = 48
    scene.render.fps = 24
    liquid(box('Pool',(0,0,-.8),(3.99,3.99,.8)))
    bpy.ops.mesh.primitive_uv_sphere_add(radius=.2,location=(0,0,.76))
    drop = liquid(bpy.context.object)
    drop.use_initial_velocity = True
    drop.velocity_coord = (0,0,-1.15)
    domain = box('Tank',(0,0,0),(4,4,2.4))
    mod = domain.modifiers.new('Mantaflow','FLUID')
    mod.fluid_type = 'DOMAIN'
    d = mod.domain_settings
    d.domain_type = 'LIQUID'
    d.resolution_max = 80
    d.use_mesh = True
    d.mesh_scale = 2
    d.use_diffusion = True
    d.viscosity_base = 4
    d.viscosity_exponent = 5
    d.surface_tension = 1.2
    d.flip_ratio = .90
    d.timesteps_max = 8
    d.cache_directory = str(root/'cache')
    d.cache_frame_end = scene.frame_end
    d.cache_type = 'ALL'
    bpy.ops.wm.save_as_mainfile(filepath=str(root/'tank.blend'))
    record('start_bake')
    assert 'FINISHED' in bpy.ops.fluid.bake_all()
    record('end_bake')
    bpy.ops.wm.save_as_mainfile(filepath=str(root/'baked.blend'))

if sys.argv[-1]=='render':
    bpy.ops.wm.open_mainfile(filepath=str(root/'baked.blend'))
    scene = bpy.context.scene
    scene.render.engine = 'CYCLES'
    scene.cycles.device = 'CPU'
    scene.render.threads_mode = 'FIXED'
    scene.render.threads = 2
    scene.cycles.samples = 12
    scene.cycles.use_denoising = True
    scene.cycles.max_bounces = 5
    scene.render.resolution_x = scene.render.resolution_y = 540
    scene.render.resolution_percentage = 100
    scene.render.use_persistent_data = True
    scene.render.image_settings.file_format = 'PNG'
    scene.view_settings.view_transform = 'AgX'
    scene.view_settings.look = 'AgX - Medium High Contrast'
    scene.world = bpy.data.worlds.new('Dark studio')
    scene.world.color = (.021,.002,.003)
    tank = bpy.data.objects['Tank']
    water = bpy.data.materials.new('Crimson')
    water.use_nodes = True
    tree = water.node_tree
    shader = tree.nodes.get('Principled BSDF')
    shader.inputs['Base Color'].default_value = (.26,.001,.004,1)
    shader.inputs['Roughness'].default_value = .115
    shader.inputs['Transmission Weight'].default_value = .64
    shader.inputs['IOR'].default_value = 1.36
    volume = tree.nodes.new('ShaderNodeVolumeAbsorption')
    volume.inputs['Color'].default_value = (.82,.012,.02,1)
    volume.inputs['Density'].default_value = 6
    tree.links.new(volume.outputs[0],tree.nodes.get('Material Output').inputs['Volume'])
    tank.data.materials.append(water)
    for face in tank.data.polygons: face.use_smooth=True
    def aim(obj,z):
        obj.rotation_euler = (Vector((0,0,z))-obj.location).to_track_quat('-Z','Y').to_euler()
    bpy.ops.object.camera_add(location=(0,-5.7,.58))
    scene.camera = bpy.context.object
    scene.camera.data.lens = 88
    aim(scene.camera,-.015)
    for pos,power,width,height,color in [((-2,1,2),105,2,.22,(1,.72,.56)),((2,1.8,.65),90,1.55,.14,(1,.22,.13)),((0,2,.22),68,3,.44,(1,.008,.01)),((-.6,-1.7,1.8),32,.4,1.4,(1,.26,.23))]:
        bpy.ops.object.light_add(type='AREA',location=pos)
        lamp=bpy.context.object
        lamp.data.shape='RECTANGLE'
        lamp.data.size, lamp.data.size_y = width,height
        lamp.data.energy, lamp.data.color = power,color
        aim(lamp,-.32)
    scene.render.filepath=str(root/'frames'/'pool-')
    bpy.ops.wm.save_as_mainfile(filepath=str(root/'lit.blend'))
    record('start_render')
    bpy.app.handlers.render_write.append(lambda s,*_: record('frame_%d'%s.frame_current))
    bpy.ops.render.render(animation=True)
    record('end_render')
