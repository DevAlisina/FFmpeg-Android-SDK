import pathlib, subprocess, sys, re, json
root, abi, readelf = pathlib.Path(sys.argv[1]), sys.argv[2], sys.argv[3]
libs = ['avutil','swresample','swscale','avcodec','avformat','avfilter','avdevice']
expected = {'arm64-v8a':'AArch64','armeabi-v7a':'ARM','x86':'Intel 80386','x86_64':'Advanced Micro Devices X86-64'}[abi]
report = []
version = dict(line.split('=',1) for line in (root/'build-info/version.txt').read_text().splitlines())['version']
if version == '9.1':
    majors = dict(avutil=61, avcodec=63, avformat=63, avdevice=63, avfilter=12, swscale=10, swresample=7)
    for lib, major in majors.items():
        header = root/'include'/('lib'+lib)/'version_major.h'
        if not header.exists():
            header = header.with_name('version.h')
        assert re.search(r'^\s*#\s*define\s+LIB'+lib.upper()+r'_VERSION_MAJOR\s+'+str(major)+r'\b', header.read_text(), re.M), header
runtime = root/'lib/libc++_shared.so'
for lib in libs + (['c++_shared'] if runtime.is_file() else []):
    path = root / 'lib' / f'lib{lib}.so'
    assert path.is_file(), path
    header = subprocess.check_output([readelf,'-h',str(path)],text=True)
    assert re.search(r'Machine:\s*'+re.escape(expected)+r'\s*$',header,re.M), header
    dyn = subprocess.check_output([readelf,'-d',str(path)],text=True)
    assert re.search(r'\(SONAME\).*\[lib'+re.escape(lib)+r'\.so\]',dyn), dyn
    needed = re.findall(r'\(NEEDED\).*?\[(.*?)\]',dyn)
    for dep in needed:
        assert dep in {'libc.so','libm.so','libdl.so','liblog.so','libandroid.so','libmediandk.so','libcamera2ndk.so','libz.so','libatomic.so','libjnigraphics.so','libEGL.so','libGLESv2.so','libvulkan.so','libOpenSLES.so'} or (root/'lib'/dep).is_file(), ('Unpackaged runtime dependency',dep)
        assert not re.search(r'\.so\.\d',dep), dep
        if dep.startswith(tuple('lib'+n+'.' for n in libs)):
            assert (root/'lib'/dep).is_file(), dep
    ph = subprocess.check_output([readelf,'-lW',str(path)],text=True)
    loads = [line.split() for line in ph.splitlines() if line.strip().startswith('LOAD ')]
    assert loads
    if abi in ('arm64-v8a','x86_64'):
        assert all(int(line[-1],16)>=16384 for line in loads), ph
    report.append({'library':path.name,'needed':needed,'size':path.stat().st_size})
(root/'build-info'/'validation.json').write_text(json.dumps(report,indent=2))
