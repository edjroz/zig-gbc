//! CPU Register File
//! SM83 registers with flag accessors

const std = @import("std");

/// CPU Flags (lower 4 bits always 0)
pub const Flags = packed struct(u8) {
    _unused: u4 = 0,
    c: bool = false, // Carry
    h: bool = false, // Half-carry
    n: bool = false, // Subtract
    z: bool = false, // Zero

    pub fn toU8(self: Flags) u8 {
        return @bitCast(self);
    }

    pub fn fromU8(val: u8) Flags {
        var flags: Flags = @bitCast(val);
        flags._unused = 0; // Lower 4 bits always 0
        return flags;
    }
};

/// SM83 CPU Registers
pub const Registers = struct {
    a: u8 = 0x01,
    f: Flags = .{ .z = true, .n = false, .h = true, .c = true }, // 0xB0
    b: u8 = 0x00,
    c: u8 = 0x13,
    d: u8 = 0x00,
    e: u8 = 0xD8,
    h: u8 = 0x01,
    l: u8 = 0x4D,
    sp: u16 = 0xFFFE,
    pc: u16 = 0x0100, // After boot ROM

    // 16-bit register pair accessors

    pub fn getAF(self: *const Registers) u16 {
        return (@as(u16, self.a) << 8) | self.f.toU8();
    }

    pub fn setAF(self: *Registers, val: u16) void {
        self.a = @truncate(val >> 8);
        self.f = Flags.fromU8(@truncate(val));
    }

    pub fn getBC(self: *const Registers) u16 {
        return (@as(u16, self.b) << 8) | self.c;
    }

    pub fn setBC(self: *Registers, val: u16) void {
        self.b = @truncate(val >> 8);
        self.c = @truncate(val);
    }

    pub fn getDE(self: *const Registers) u16 {
        return (@as(u16, self.d) << 8) | self.e;
    }

    pub fn setDE(self: *Registers, val: u16) void {
        self.d = @truncate(val >> 8);
        self.e = @truncate(val);
    }

    pub fn getHL(self: *const Registers) u16 {
        return (@as(u16, self.h) << 8) | self.l;
    }

    pub fn setHL(self: *Registers, val: u16) void {
        self.h = @truncate(val >> 8);
        self.l = @truncate(val);
    }

    /// Increment HL and return old value (for (HL+) addressing)
    pub fn getHLInc(self: *Registers) u16 {
        const val = self.getHL();
        self.setHL(val +% 1);
        return val;
    }

    /// Decrement HL and return old value (for (HL-) addressing)
    pub fn getHLDec(self: *Registers) u16 {
        const val = self.getHL();
        self.setHL(val -% 1);
        return val;
    }

    // Flag helpers

    pub fn setZ(self: *Registers, val: bool) void {
        self.f.z = val;
    }

    pub fn setN(self: *Registers, val: bool) void {
        self.f.n = val;
    }

    pub fn setH(self: *Registers, val: bool) void {
        self.f.h = val;
    }

    pub fn setC(self: *Registers, val: bool) void {
        self.f.c = val;
    }

    pub fn setFlags(self: *Registers, z: ?bool, n: ?bool, h: ?bool, c: ?bool) void {
        if (z) |v| self.f.z = v;
        if (n) |v| self.f.n = v;
        if (h) |v| self.f.h = v;
        if (c) |v| self.f.c = v;
    }

    /// Initialize registers for GBC mode
    pub fn initGbc(self: *Registers) void {
        self.a = 0x11;
        self.f = Flags.fromU8(0x80); // Z=1, others 0
        self.b = 0x00;
        self.c = 0x00;
        self.d = 0xFF;
        self.e = 0x56;
        self.h = 0x00;
        self.l = 0x0D;
        self.sp = 0xFFFE;
        self.pc = 0x0100;
    }

    /// Initialize registers for DMG mode
    pub fn initDmg(self: *Registers) void {
        self.a = 0x01;
        self.f = Flags.fromU8(0xB0);
        self.b = 0x00;
        self.c = 0x13;
        self.d = 0x00;
        self.e = 0xD8;
        self.h = 0x01;
        self.l = 0x4D;
        self.sp = 0xFFFE;
        self.pc = 0x0100;
    }
};

test "register pairs" {
    var regs = Registers{};

    regs.setBC(0x1234);
    try std.testing.expectEqual(@as(u8, 0x12), regs.b);
    try std.testing.expectEqual(@as(u8, 0x34), regs.c);
    try std.testing.expectEqual(@as(u16, 0x1234), regs.getBC());

    regs.setHL(0xABCD);
    try std.testing.expectEqual(@as(u16, 0xABCD), regs.getHL());
    try std.testing.expectEqual(@as(u16, 0xABCD), regs.getHLInc());
    try std.testing.expectEqual(@as(u16, 0xABCE), regs.getHL());
}

test "flags" {
    var regs = Registers{};

    regs.f = Flags.fromU8(0xF0);
    try std.testing.expect(regs.f.z);
    try std.testing.expect(regs.f.n);
    try std.testing.expect(regs.f.h);
    try std.testing.expect(regs.f.c);

    regs.setFlags(false, true, null, false);
    try std.testing.expect(!regs.f.z);
    try std.testing.expect(regs.f.n);
    try std.testing.expect(regs.f.h); // Unchanged
    try std.testing.expect(!regs.f.c);
}
