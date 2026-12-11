"""Exercise the actual libmpv SW render API, not a decoder screenshot.

OPX_MPV_LIBRARY=/path/to/libmpv.so.2 python3 -m unittest discover -s tool -p test_software_orientation.py
"""
import ctypes as c
import importlib.util
import os
from pathlib import Path
import tempfile
import time
import unittest


class Param(c.Structure):
    _fields_ = [('type', c.c_int), ('data', c.c_void_p)]


@unittest.skipUnless(os.environ.get('OPX_MPV_LIBRARY'), 'Explicit native libmpv required')
class SoftwareOrientationTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory(prefix='opx-software-orientation-')
        cls.output = Path(cls.temp.name)
        spec = importlib.util.spec_from_file_location('prepare_orientation', Path(__file__).with_name('prepare_orientation.py'))
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        cls.cases = module.prepare(cls.output)
        cls.lib = c.CDLL(os.environ['OPX_MPV_LIBRARY'])
        signatures = {
            'mpv_create': ([], c.c_void_p),
            'mpv_set_option_string': ([c.c_void_p,c.c_char_p,c.c_char_p],c.c_int),
            'mpv_initialize': ([c.c_void_p],c.c_int),
            'mpv_command': ([c.c_void_p,c.POINTER(c.c_char_p)],c.c_int),
            'mpv_get_property': ([c.c_void_p,c.c_char_p,c.c_int,c.c_void_p],c.c_int),
            'mpv_render_context_create': ([c.POINTER(c.c_void_p),c.c_void_p,c.POINTER(Param)],c.c_int),
            'mpv_render_context_render': ([c.c_void_p,c.POINTER(Param)],c.c_int),
            'mpv_render_context_free': ([c.c_void_p],None),
            'mpv_terminate_destroy': ([c.c_void_p],None),
        }
        for name,(args,result) in signatures.items():
            fn=getattr(cls.lib,name);fn.argtypes=args;fn.restype=result

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def render_case(self, name):
        sample = next(s for s in self.cases if s['id']==name)
        width,height=sample['width'],sample['height']
        handle=self.lib.mpv_create()
        self.assertTrue(handle)
        context=c.c_void_p()
        try:
            for key,value in [(b'vo',b'libmpv'),(b'ao',b'null'),(b'hwdec',b'no'),(b'config',b'no')]:
                self.assertGreaterEqual(self.lib.mpv_set_option_string(handle,key,value),0)
            if os.environ.get('OPX_MPV_DIAGNOSTICS'):
                self.lib.mpv_set_option_string(handle,b'log-file',b'/tmp/opx-sw-native.log')
                self.lib.mpv_set_option_string(handle,b'msg-level',b'all=v')
            self.assertGreaterEqual(self.lib.mpv_initialize(handle),0)
            api=c.create_string_buffer(b'sw')
            self.assertGreaterEqual(self.lib.mpv_render_context_create(c.byref(context),handle,
                (Param*2)(Param(1,c.cast(api,c.c_void_p)),Param())),0)
            command=(c.c_char_p*3)(b'loadfile',str(self.output/sample['file']).encode(),None)
            self.assertGreaterEqual(self.lib.mpv_command(handle,command),0)
            size=(c.c_int*2)(width,height)
            format_=c.create_string_buffer(b'rgb0')
            stride=c.c_size_t(width*4)
            pixels=(c.c_uint8*(width*height*4))()
            params=(Param*5)(Param(17,c.cast(size,c.c_void_p)),
                Param(18,c.cast(format_,c.c_void_p)),Param(19,c.cast(c.byref(stride),c.c_void_p)),
                Param(20,c.cast(pixels,c.c_void_p)),Param())
            deadline=time.monotonic()+10
            position=c.c_double()
            while time.monotonic()<deadline:
                self.assertGreaterEqual(self.lib.mpv_render_context_render(context,params),0)
                self.lib.mpv_get_property(handle,b'time-pos',5,c.byref(position))
                if position.value>.5:break
                time.sleep(.02)
            self.assertGreater(position.value,.5,'Playback failed to advance')
            actual=[]
            for x,y in [(width//4,height//4),(3*width//4,height//4),
                        (width//4,3*height//4),(3*width//4,3*height//4)]:
                r,g,b=pixels[(y*width+x)*4:(y*width+x)*4+3]
                actual.append('yellow' if r>b+60 and g>b+60 and abs(r-g)<30
                              else ['red','green','blue'][[r,g,b].index(max(r,g,b))])
            rotation=c.c_int64()
            self.lib.mpv_get_property(handle,b'video-out-params/rotate',4,c.byref(rotation))
            self.assertEqual(actual,sample['colors'],f'output rotation={rotation.value}')
        finally:
            if context.value:self.lib.mpv_render_context_free(context)
            self.lib.mpv_terminate_destroy(handle)

    def test_plain_landscape(self):self.render_case('sdr-landscape')
    def test_plain_portrait(self):self.render_case('sdr-portrait')
    def test_rotate_90(self):self.render_case('rotate-90')
    def test_rotate_180(self):self.render_case('rotate-180')
    def test_rotate_270(self):self.render_case('rotate-270')


if __name__ == '__main__':unittest.main()
