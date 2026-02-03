const std = @import("std");
const bench = @import("bench.zig");

test "bench" {
    try bench.run(std.testing.allocator, struct {
        pub fn Noop(b: *bench.B) !void {
            while (b.loop()) {
                // the benchmark does nothing, so it should take close to 0ns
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
