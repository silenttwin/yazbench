const std = @import("std");
const time = std.time;
const Timer = time.Timer;
const Instant = time.Instant;
const Type = std.builtin.Type;
const Allocator = std.mem.Allocator;
const Alignment = std.mem.Alignment;

var stderr_buffer: [1 << 10]u8 = undefined;
var stderr_writer = std.fs.File.stderr().writer(&stderr_buffer);
var stderr = &stderr_writer.interface;

/// The signature of benchmark functions
pub const BenchmarkFn = fn (*B) anyerror!void;

/// Runs the suite of benchmarks
///
/// suite must be a struct with methods defined for each benchmark e.g.
///
/// try bench.run(std.testing.allocator, struct {
///     pub fn Hello_World(b: *bench.B) !void {
///        while (b.loop()) {
///            // ...
///         }
///     }
/// });
pub fn run(allocator: Allocator, suite: anytype) !void {
    if (@typeInfo(suite) != .@"struct") @compileError("suite must be a struct");

    const want_params = @typeInfo(BenchmarkFn).@"fn".params;
    comptime var benchmarks: []const Benchmark = &[0]Benchmark{};
    inline for (@typeInfo(suite).@"struct".decls) |decl| {
        const field = @field(suite, decl.name);
        const field_info = @typeInfo(@TypeOf(field));
        if (field_info != .@"fn") {
            continue;
        }

        const func_params = field_info.@"fn".params;
        if (comptime !std.mem.eql(Type.Fn.Param, func_params, want_params)) {
            continue;
        }

        benchmarks = benchmarks ++ .{Benchmark{
            .name = decl.name,
            .body = field,
        }};
    }

    if (benchmarks.len == 0) {
        std.debug.print("no benchmark functions (fn (*B) !void) declared\n", .{});
        return;
    }

    for (benchmarks) |b| {
        const report = try b.run(allocator);
        try report.print(stderr);
    }
}

/// Holds the state for each benchmark
pub const B = struct {
    /// The benchmark timer
    timer: Timer,
    /// The maximum number of times the benchmark is allowed to run
    limit: u128,
    /// Allocator to use if count/total bytes tracking is desired
    allocator: Allocator,
    /// Direct reference to the BenchAllocator - e.g. to get access to the underliyng allocator
    b_allocator: *BenchAllocator,
    /// The total number of times the benchmark ran
    iters: u64 = 0,
    /// The total duration of all the benchmark runs
    duration: u128 = 0,

    /// Returns `true` if the benchmark should continue running
    pub inline fn loop(self: *@This()) bool {
        if (self.iters >= self.limit) {
            return false;
        }
        self.iters += 1;
        self.startTimer();
        return true;
    }

    inline fn startTimer(self: *@This()) void {
        self.timer.reset();
    }

    inline fn stopTimer(self: *@This()) void {
        self.duration += self.timer.lap();
    }

    inline fn resetTimer(self: *@This()) void {
        self.iters = 0;
        self.duration = 0;
        self.timer.reset();
    }
};

/// Holds an instance of each benchmark function defined in the suite
pub const Benchmark = struct {
    name: []const u8,
    body: *const BenchmarkFn,

    pub fn run(self: *const @This(), allocator: Allocator) !Report {
        const max_iters: u64 = 1e6;
        const max_dur: u64 = 1 * time.ns_per_s;

        var balloc = BenchAllocator{ .parent = allocator };

        var b = B{
            .timer = try Timer.start(),
            .limit = 1,
            .allocator = balloc.allocator(),
            .b_allocator = &balloc,
        };

        var start = try Timer.start();
        while (b.iters < max_iters and start.read() < max_dur) {
            balloc.reset();
            const prev_iters = b.iters;
            b.resetTimer();
            try self.body(&b);
            b.stopTimer();
            // fail if the benchmark made no progress i.e. `b.loop()` wasn't called
            try std.testing.expect(b.iters > prev_iters);
            b.limit *= 10;
        }

        return .{
            .name = self.name,
            .duration = b.duration,
            .iters = b.iters,
            .alloc_bytes = balloc.alloc_bytes,
            .alloc_count = balloc.alloc_count,
        };
    }
};

/// Holds details about a reported value e.g. ns/op, etc.
pub const ReportValue = struct {
    raw: u64,
    value: u64,
    title: []const u8,
};

/// Holds a summary of the benchmark run
pub const Report = struct {
    /// The name of the benchmark
    name: []const u8,
    /// The total duration of the benchmark in nanoseconds
    duration: u128,
    /// The number of times the benchmark ran
    iters: u64,
    /// The total number of bytes allocated
    alloc_bytes: u64,
    /// The total number of allocations
    alloc_count: u64,

    /// Prints the benchmark report in a human-friendly form
    pub fn print(self: *const @This(), writer: *std.Io.Writer) error{WriteFailed}!void {
        const dur = self.durationPerOp();
        const bytes = self.allocBytesPerOp();
        const allocs = self.allocCountPerOp();

        try writer.print("bench: {s:<20} {d:>20} {s}/op {d:>20} {s}/op {d:>20} {s}/op {d:>20} iters\n", .{
            self.name,
            dur.value,
            dur.title,
            bytes.value,
            bytes.title,
            allocs.value,
            allocs.title,
            self.iters,
        });

        try writer.flush();
    }

    /// Returns the report value for the duration
    pub fn durationPerOp(self: *const @This()) ReportValue {
        const ns: u64 = @intCast(self.duration / @max(1, self.iters));

        return if (ns >= time.ns_per_s)
            .{ .raw = ns, .value = ns / time.ns_per_s, .title = " s" }
        else if (ns >= time.ns_per_ms)
            .{ .raw = ns, .value = ns / time.ns_per_ms, .title = "ms" }
        else if (ns >= time.ns_per_us)
            .{ .raw = ns, .value = ns / time.ns_per_us, .title = "us" }
        else
            .{ .raw = ns, .value = ns, .title = "ns" };
    }

    /// Returns the report value for the total number of allocations
    pub fn allocCountPerOp(self: *const @This()) ReportValue {
        const n = self.alloc_count / @max(1, self.iters);
        if (n == 1) {
            return .{ .raw = n, .value = n, .title = " alloc" };
        }
        return .{ .raw = n, .value = n, .title = "allocs" };
    }

    /// Returns the report value for the total bytes allocated
    pub fn allocBytesPerOp(self: *const @This()) ReportValue {
        const b = self.alloc_bytes / @max(1, self.iters);
        return .{ .raw = b, .value = b, .title = "b" };
    }
};

/// A wrapper around a supplied allocator that allows tracking allocation count and total bytes
pub const BenchAllocator = struct {
    parent: Allocator,
    alloc_bytes: u64 = 0,
    alloc_count: u64 = 0,
    free_bytes: u64 = 0,
    free_count: u64 = 0,

    pub fn allocator(self: *@This()) Allocator {
        return .{
            .ptr = self,
            .vtable = &.{
                .alloc = alloc,
                .resize = resize,
                .remap = remap,
                .free = free,
            },
        };
    }

    pub fn reset(self: *@This()) void {
        self.alloc_bytes = 0;
        self.alloc_count = 0;
        self.free_bytes = 0;
        self.free_count = 0;
    }

    pub fn alloc(ptr: *anyopaque, len: usize, ptr_align: Alignment, ret_addr: usize) ?[*]u8 {
        const self: *@This() = @ptrCast(@alignCast(ptr));
        const m = self.parent.rawAlloc(len, ptr_align, ret_addr);
        if (m != null) {
            self.alloc_bytes += len;
            self.alloc_count += 1;
        }
        return m;
    }

    pub fn resize(ptr: *anyopaque, buf: []u8, buf_align: Alignment, new_len: usize, ret_addr: usize) bool {
        const self: *@This() = @ptrCast(@alignCast(ptr));
        const ok = self.parent.rawResize(buf, buf_align, new_len, ret_addr);
        if (ok) {
            self.alloc_bytes -= buf.len;
            self.alloc_bytes += new_len;
            self.alloc_count += 1;
        }
        return ok;
    }

    pub fn free(ptr: *anyopaque, buf: []u8, buf_align: Alignment, ret_addr: usize) void {
        const self: *@This() = @ptrCast(@alignCast(ptr));
        self.free_bytes += buf.len;
        self.free_count += 1;
        return self.parent.rawFree(buf, buf_align, ret_addr);
    }

    pub fn remap(ptr: *anyopaque, buf: []u8, buf_align: Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
        const self: *@This() = @ptrCast(@alignCast(ptr));
        return self.parent.rawRemap(buf, buf_align, new_len, ret_addr);
    }
};
