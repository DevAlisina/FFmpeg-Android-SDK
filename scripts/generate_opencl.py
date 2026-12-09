#!/usr/bin/env python3
"""Generate private typed OpenCL forwarding functions from pinned Khronos headers."""
import pathlib
import re
import sys

header, output = map(pathlib.Path, sys.argv[1:])
pattern = re.compile(r"extern\s+CL_API_ENTRY\s+(?:CL_API_PREFIX__\w+\s+)?([\w\s*]+?)\s+CL_API_CALL\s+(cl\w+)\s*\(([^;]*?)\)\s*CL_API_SUFFIX__VERSION_(\d_\d)(?:_DEPRECATED)?\s*;")
matches = [m.groups() for m in pattern.finditer(header.read_text())
           if m[4].startswith("1_") or m[2] == "clCreateCommandQueueWithProperties"]
if len(matches) != 90 or len({m[1] for m in matches}) != 90:
    raise SystemExit("Unexpected OpenCL header API; review generator")
def argnames(params):
    if params.strip() == "void":
        return []
    parts, start, depth = [], 0, 0
    for i, ch in enumerate(params):
        if ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
        elif ch == "," and depth == 0:
            parts.append(params[start:i])
            start = i + 1
    parts.append(params[start:])
    names = []
    for part in parts:
        callback = re.search(r"\(\s*CL_CALLBACK\s*\*\s*(\w+)\s*\)", part)
        name = callback or re.search(r"(\w+)\s*(?:\[[^\]]*\]\s*)*$", part)
        if not name:
            raise ValueError(part)
        names.append(name[1])
    return names

code = r'''/* Generated from Khronos OpenCL-Headers; forwarding glue is project code. */
#define CL_TARGET_OPENCL_VERSION 300
#define CL_USE_DEPRECATED_OPENCL_1_0_APIS
#define CL_USE_DEPRECATED_OPENCL_1_1_APIS
#define CL_USE_DEPRECATED_OPENCL_1_2_APIS
#include <CL/cl.h>
#include <CL/cl_ext.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stddef.h>
#ifndef OPENCL_PRIMARY
#define OPENCL_PRIMARY "libOpenCL.so"
#endif
#ifndef OPENCL_SECONDARY
#define OPENCL_SECONDARY "libOpenCL-pixel.so"
#endif
/* Only public loader names; no private path bypass or bundled vendor driver.
 * Retain the selected handle for the lifetime of OpenCL objects. */
static pthread_once_t once = PTHREAD_ONCE_INIT;
static void *driver;
static void load_driver(void)
{
    const char *names[] = { OPENCL_PRIMARY, OPENCL_SECONDARY };
    for (size_t i = 0; i < sizeof(names) / sizeof(names[0]); ++i) {
        void *handle = dlopen(names[i], RTLD_NOW | RTLD_LOCAL);
        if (!handle) continue;
        typedef cl_int (CL_API_CALL *platform_fn)(cl_uint, cl_platform_id *, cl_uint *);
        platform_fn get = (platform_fn)dlsym(handle, "clGetPlatformIDs");
        cl_uint count = 0;
        if (get && get(0, NULL, &count) == CL_SUCCESS && count) {
            driver = handle;
            return;
        }
        dlclose(handle);
    }
}
static void *resolve(const char *name)
{
    pthread_once(&once, load_driver);
    return driver ? dlsym(driver, name) : NULL;
}
'''
for ret, name, params, version in matches:
    ret = ret.strip()
    names = argnames(params)
    args = ", ".join(names)
    if ret == "cl_int":
        fallback = "return CL_INVALID_OPERATION;"
        if name == "clGetPlatformIDs":
            fallback = "if (num_platforms) *num_platforms = 0; return CL_PLATFORM_NOT_FOUND_KHR;"
    elif ret == "void":
        fallback = "return;"
    else:
        fallback = ("if (errcode_ret) *errcode_ret = CL_INVALID_OPERATION; " if "errcode_ret" in names else "") + "return NULL;"
    code += f"\n{ret} CL_API_CALL {name}({params})\n{{\n"
    code += f"    typedef {ret} (CL_API_CALL *fn_type)({params});\n"
    code += f'    fn_type dispatch_fn = (fn_type)resolve("{name}");\n'
    code += f"    if (!dispatch_fn) {{ {fallback} }}\n"
    code += f"    {'return ' if ret != 'void' else ''}dispatch_fn({args});\n}}\n"
output.write_text(code)
