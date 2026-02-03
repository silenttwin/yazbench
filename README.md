# yazbench
Yet another zig benchmarking helper inspired by Go's testing/bench


## Why Another One?

I'm spoiled by the simplicity of benchmarking in Go.

- Write a function that does some work
- You get intuitive timing: a noop function call doesn't take more than a couple _nano_seconds
- If it allocates, you get an indication of how much memory was allocated
- Benchmarking is integrated with the testing framework

## Installation

```bash
zig fetch --save=yazbench git+https://github.com/silenttwin/yazbench
```

## Setup

```zig
// buid.zig

const yazbench_mod = b.dependency("yazbench", .{
    .target = target,
    .optimize = optimize,
}).module("yazbench");

// add the import the the relevant modules
mod_tests.root_module.addImport("yazbench", yazbench_mod);
exe_tests.root_module.addImport("yazbench", yazbench_mod);
```

## Usage

Define your benchmark functions:

```zig
const bench = @import("bench.zig");

test "bench" {
    try bench.run(std.testing.allocator, struct {
        // define the benchmark function
        pub fn Noop(b: *bench.B) !void {
            // maybe do some setup...

            // finally, run the benchmark while `b.loop()` return `true`
            while (b.loop()) {
                // benchmark code here
            }
        }

        pub fn Sum(b: *bench.B) !void {
            var res: u64 = 0;
            while (b.loop()) {
                res = 0;
                for (0..41) |_| {
                    res += 1;
                }
            }
            try std.testing.expect(res == 41);
        }

        pub fn Fib(b: *bench.B) !void {
            var res: u64 = 0;
            while (b.loop()) {
                res = fib(35);
            }
            try std.testing.expect(res == 9227465);
        }

        // allocations can be tracked by using the `b.allocator`
        pub fn Allocation(b: *bench.B) !void {
            while (b.loop()) {
                var buf: []u8 = try b.allocator.alloc(u8, 32);
                defer b.allocator.free(buf);

                try std.testing.expect(buf.len == 32);

                // do something with the buffer
                buf[0] = undefined;

            }
        }
    });
}

pub fn fib(n: u64) u64 {
    if (n <= 1) {
        return n;
    }
    return fib(n - 1) + fib(n - 2);
}
```

You can run your tests with `zig build test` and the benchmark results will be printed to stderr.


## Example Output

```
bench: Noop                                    0 ns/op                    0 b/op                    0 allocs/op              1000000 iters
bench: Sum                                     0 ns/op                    0 b/op                    0 allocs/op              1000000 iters
bench: Fib                                   952 us/op                    0 b/op                    0 allocs/op                  100 iters
bench: Allocation                              0 ns/op                   32 b/op                    1  alloc/op               100000 iters
```
