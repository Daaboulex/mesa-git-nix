import sys

import numpy
import pyopencl

[platform] = pyopencl.get_platforms()
[device] = platform.get_devices()
print(platform.name, device.name, device.driver_version)
assert platform.name == "rusticl", platform.name
assert "llvmpipe" in device.name, device.name
assert sys.argv[1] in device.driver_version, device.driver_version

context = pyopencl.Context([device])
queue = pyopencl.CommandQueue(context)
given = numpy.arange(1024, dtype=numpy.int32)
flags = pyopencl.mem_flags
taken = pyopencl.Buffer(context, flags.READ_ONLY | flags.COPY_HOST_PTR, hostbuf=given)
made = pyopencl.Buffer(context, flags.WRITE_ONLY, given.nbytes)
program = pyopencl.Program(
    context,
    "kernel void square(global const int *a, global int *b) { size_t i = get_global_id(0); b[i] = a[i] * a[i]; }",
).build()
program.square(queue, given.shape, None, taken, made)
result = numpy.empty_like(given)
pyopencl.enqueue_copy(queue, result, made)
assert (result == given * given).all(), result
