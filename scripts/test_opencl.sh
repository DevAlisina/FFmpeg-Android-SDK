#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
INC=${1:?OpenCL include directory}
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
python3 "$ROOT/scripts/generate_opencl.py" "$INC/CL/cl.h" "$TMP/dispatch.c"
cat > "$TMP/mock.c" <<'EOF'
#include <CL/cl.h>
cl_int clGetPlatformIDs(cl_uint n, cl_platform_id *p, cl_uint *count) {
    if (count) *count = 1;
    if (n && p) p[0] = (cl_platform_id)(size_t)1;
    return CL_SUCCESS;
}
cl_int clGetDeviceIDs(cl_platform_id p, cl_device_type t, cl_uint n, cl_device_id *d, cl_uint *count) {
    if (count) *count = 2;
    return CL_SUCCESS;
}
EOF
cat > "$TMP/test.c" <<'EOF'
#include <assert.h>
#include <CL/cl.h>
#include <CL/cl_ext.h>
int main(int argc, char **argv) {
    cl_uint count = 99;
    cl_int result = clGetPlatformIDs(0, 0, &count);
    if (argc == 1) {
        assert(result == CL_PLATFORM_NOT_FOUND_KHR && count == 0);
    } else {
        assert(result == CL_SUCCESS && count == 1);
        assert(clGetDeviceIDs(0, CL_DEVICE_TYPE_GPU, 0, 0, &count) == CL_SUCCESS && count == 2);
    }
    cl_int error = CL_SUCCESS;
    assert(clCreateBuffer(0, 0, 1, 0, &error) == 0 && error == CL_INVALID_OPERATION);
    assert(clGetExtensionFunctionAddressForPlatform(0, "missing") == 0);
    return 0;
}
EOF
cc -I"$INC" -shared -fPIC "$TMP/mock.c" -o "$TMP/mock.so"
cc -I"$INC" "-DOPENCL_PRIMARY=\"$TMP/mock.so\"" "-DOPENCL_SECONDARY=\"$TMP/nonexistent.so\"" "$TMP/dispatch.c" "$TMP/test.c" -ldl -pthread -o "$TMP/test"
"$TMP/test" mock
mv "$TMP/mock.so" "$TMP/disabled.so"
"$TMP/test"
echo "OpenCL host dispatch tests passed (driver present, absent, missing symbols)"
