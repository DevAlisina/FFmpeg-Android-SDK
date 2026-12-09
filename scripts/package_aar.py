"""Build a native-only AAR/Prefab package from four extracted SDKs."""
import argparse, io, json, pathlib, zipfile
p=argparse.ArgumentParser(); p.add_argument('root',type=pathlib.Path); p.add_argument('api',type=int,choices=[21,24]); p.add_argument('output',type=pathlib.Path); a=p.parse_args()
abis=['arm64-v8a','armeabi-v7a','x86','x86_64']
modules={'avutil':[], 'swresample':['avutil'], 'swscale':['avutil'], 'avcodec':['avutil','swresample'], 'avformat':['avcodec','avutil'], 'avfilter':['avformat','avcodec','swscale','swresample','avutil'], 'avdevice':['avfilter','avformat','avcodec','avutil']}
roots={abi:a.root/abi for abi in abis}
versions=[]
for abi,r in roots.items():
    meta=dict(l.split('=',1) for l in (r/'build-info/version.txt').read_text().splitlines())
    assert meta['abi']==abi and int(meta['api'])==a.api
    versions.append(meta['version'])
assert len(set(versions))==1
runtime_present=[(r/'lib/libc++_shared.so').is_file() for r in roots.values()]
assert all(runtime_present) or not any(runtime_present), 'Inconsistent C++ runtime across ABIs'
stl='c++_shared' if all(runtime_present) else 'none'
opencl_present=[(r/'include/CL/cl.h').is_file() for r in roots.values()]
assert all(opencl_present) or not any(opencl_present), 'Inconsistent OpenCL profile across ABIs'
optional_native = '<application><uses-native-library android:name="libOpenCL.so" android:required="false"/><uses-native-library android:name="libOpenCL-pixel.so" android:required="false"/></application>' if all(opencl_present) else ''
with zipfile.ZipFile(a.output,'w',zipfile.ZIP_DEFLATED) as z:
    def put(name,obj): z.writestr(name,json.dumps(obj,indent=2))
    z.writestr('AndroidManifest.xml',f'<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="org.ffmpeg.android.nativeapi{a.api}"><uses-sdk android:minSdkVersion="{a.api}"/>{optional_native}</manifest>')
    b=io.BytesIO()
    with zipfile.ZipFile(b,'w'): pass
    z.writestr('classes.jar',b.getvalue())
    put('prefab/prefab.json',{'name':'FFmpeg','schema_version':2,'version':versions[0],'dependencies':[]})
    for module,deps in modules.items():
        base=f'prefab/modules/{module}'
        put(f'{base}/module.json',{'export_libraries':[':'+d for d in deps],'library_name':'lib'+module})
        for abi,r in roots.items():
            d=f'{base}/libs/android.{abi}'
            put(f'{d}/abi.json',{'abi':abi,'api':a.api,'ndk':28,'stl':stl,'static':False})
            lib=r/'lib'/f'lib{module}.so'
            z.write(lib,f'{d}/{lib.name}'); z.write(lib,f'jni/{abi}/{lib.name}')
            for h in (r/'include').rglob('*.h'):
                z.write(h,f'{d}/include/{h.relative_to(r/"include")}')
    if all(runtime_present):
        for abi,r in roots.items():
            z.write(r/'lib/libc++_shared.so',f'jni/{abi}/libc++_shared.so')
    for f in (roots[abis[0]]/'licenses').rglob('*'):
        if f.is_file(): z.write(f,f'META-INF/ffmpeg/{f.relative_to(roots[abis[0]]/"licenses")}')
