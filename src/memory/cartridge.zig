//! Cartridge - ROM loading and Memory Bank Controller handling
//! Supports MBC1, MBC3, MBC5 with battery-backed SRAM

const std = @import("std");
const Allocator = std.mem.Allocator;

/// Cartridge header offsets
const HEADER = struct {
    const TITLE_START: u16 = 0x0134;
    const TITLE_END: u16 = 0x0143;
    const CGB_FLAG: u16 = 0x0143;
    const CART_TYPE: u16 = 0x0147;
    const ROM_SIZE: u16 = 0x0148;
    const RAM_SIZE: u16 = 0x0149;
};

/// MBC types
pub const MbcType = enum {
    none, // ROM only
    mbc1,
    mbc2,
    mbc3,
    mbc5,
};

/// Cartridge information parsed from header
pub const CartInfo = struct {
    title: [16]u8 = [_]u8{0} ** 16,
    gbc_flag: u8 = 0,
    mbc_type: MbcType = .none,
    rom_banks: u16 = 2,
    ram_size: usize = 0,
    has_battery: bool = false,
    has_timer: bool = false,
};

pub const Cartridge = struct {
    allocator: Allocator,
    rom: []const u8,
    ram: []u8,
    info: CartInfo,

    // MBC state
    ram_enabled: bool = false,
    rom_bank: u16 = 1,
    ram_bank: u8 = 0,

    // MBC1 specific
    mbc1_mode: bool = false, // false = ROM banking, true = RAM banking

    // MBC3 RTC
    rtc_enabled: bool = false,
    rtc_register: u8 = 0,
    rtc: RtcRegisters = .{},
    rtc_latched: RtcRegisters = .{},
    rtc_latch_written: bool = false,

    // Save file path
    save_path: ?[]const u8 = null,

    pub fn load(allocator: Allocator, rom_data: []const u8) !*Cartridge {
        if (rom_data.len < 0x150) {
            return error.InvalidRom;
        }

        var cart = try allocator.create(Cartridge);
        errdefer allocator.destroy(cart);

        cart.* = Cartridge{
            .allocator = allocator,
            .rom = rom_data,
            .ram = &[_]u8{},
            .info = parseHeader(rom_data),
        };

        // Allocate RAM if needed
        if (cart.info.ram_size > 0) {
            cart.ram = try allocator.alloc(u8, cart.info.ram_size);
            @memset(cart.ram, 0xFF);
        }

        return cart;
    }

    pub fn deinit(self: *Cartridge) void {
        if (self.ram.len > 0) {
            self.allocator.free(self.ram);
        }
        if (self.save_path) |path| {
            self.allocator.free(path);
        }
        self.allocator.destroy(self);
    }

    /// Parse cartridge header
    fn parseHeader(rom: []const u8) CartInfo {
        var info = CartInfo{};

        // Title
        var title_len: usize = 0;
        for (HEADER.TITLE_START..HEADER.TITLE_END) |i| {
            const c = rom[i];
            if (c == 0) break;
            info.title[title_len] = c;
            title_len += 1;
        }

        // CGB flag
        info.gbc_flag = rom[HEADER.CGB_FLAG];

        // Cartridge type
        const cart_type = rom[HEADER.CART_TYPE];
        info.mbc_type = switch (cart_type) {
            0x00 => .none,
            0x01, 0x02, 0x03 => .mbc1,
            0x05, 0x06 => .mbc2,
            0x0F, 0x10, 0x11, 0x12, 0x13 => .mbc3,
            0x19, 0x1A, 0x1B, 0x1C, 0x1D, 0x1E => .mbc5,
            else => .none,
        };

        // Battery
        info.has_battery = switch (cart_type) {
            0x03, 0x06, 0x09, 0x0D, 0x0F, 0x10, 0x13, 0x1B, 0x1E => true,
            else => false,
        };

        // Timer (MBC3)
        info.has_timer = switch (cart_type) {
            0x0F, 0x10 => true,
            else => false,
        };

        // ROM size
        const rom_size_code = rom[HEADER.ROM_SIZE];
        info.rom_banks = if (rom_size_code <= 8)
            @as(u16, 2) << @intCast(rom_size_code)
        else
            2;

        // RAM size
        const ram_size_code = rom[HEADER.RAM_SIZE];
        info.ram_size = switch (ram_size_code) {
            0x00 => if (info.mbc_type == .mbc2) 512 else 0,
            0x01 => 0x800, // 2 KB (unofficial)
            0x02 => 0x2000, // 8 KB
            0x03 => 0x8000, // 32 KB
            0x04 => 0x20000, // 128 KB
            0x05 => 0x10000, // 64 KB
            else => 0,
        };

        return info;
    }

    /// Check if ROM is GBC compatible
    pub fn isGbc(self: *const Cartridge) bool {
        return (self.info.gbc_flag == 0x80 or self.info.gbc_flag == 0xC0);
    }

    /// Check if ROM is GBC only
    pub fn isGbcOnly(self: *const Cartridge) bool {
        return self.info.gbc_flag == 0xC0;
    }

    /// Read from cartridge ROM (0x0000-0x7FFF)
    pub fn readRom(self: *const Cartridge, addr: u16) u8 {
        if (addr < 0x4000) {
            // Bank 0 (or switchable in MBC1 mode 1)
            var bank: u32 = 0;
            if (self.info.mbc_type == .mbc1 and self.mbc1_mode) {
                bank = (@as(u32, self.ram_bank) << 5) % self.info.rom_banks;
            }
            const offset = bank * 0x4000 + addr;
            if (offset < self.rom.len) {
                return self.rom[offset];
            }
            return 0xFF;
        } else {
            // Switchable bank
            var bank: u32 = self.rom_bank;
            if (self.info.mbc_type == .mbc1) {
                bank = ((@as(u32, self.ram_bank) << 5) | self.rom_bank) % self.info.rom_banks;
            }
            if (bank == 0 and (self.info.mbc_type == .mbc1 or self.info.mbc_type == .mbc3)) {
                bank = 1;
            }
            const offset = bank * 0x4000 + (addr - 0x4000);
            if (offset < self.rom.len) {
                return self.rom[offset];
            }
            return 0xFF;
        }
    }

    /// Read from cartridge RAM (0xA000-0xBFFF)
    pub fn readRam(self: *const Cartridge, addr: u16) u8 {
        if (!self.ram_enabled) return 0xFF;

        // MBC3 RTC registers
        if (self.info.mbc_type == .mbc3 and self.rtc_enabled) {
            return self.readRtc();
        }

        if (self.ram.len == 0) return 0xFF;

        // MBC2 has 512 nibbles
        if (self.info.mbc_type == .mbc2) {
            const offset = (addr - 0xA000) & 0x1FF;
            return self.ram[offset] | 0xF0;
        }

        const bank: u32 = if (self.info.mbc_type == .mbc1 and !self.mbc1_mode)
            0
        else
            self.ram_bank;

        const offset = bank * 0x2000 + (addr - 0xA000);
        if (offset < self.ram.len) {
            return self.ram[offset];
        }
        return 0xFF;
    }

    /// Write to cartridge registers (0x0000-0x7FFF)
    pub fn writeRom(self: *Cartridge, addr: u16, val: u8) void {
        switch (self.info.mbc_type) {
            .none => {},
            .mbc1 => self.writeMbc1(addr, val),
            .mbc2 => self.writeMbc2(addr, val),
            .mbc3 => self.writeMbc3(addr, val),
            .mbc5 => self.writeMbc5(addr, val),
        }
    }

    /// Write to cartridge RAM (0xA000-0xBFFF)
    pub fn writeRam(self: *Cartridge, addr: u16, val: u8) void {
        if (!self.ram_enabled) return;

        // MBC3 RTC registers
        if (self.info.mbc_type == .mbc3 and self.rtc_enabled) {
            self.writeRtc(val);
            return;
        }

        if (self.ram.len == 0) return;

        // MBC2 has 512 nibbles
        if (self.info.mbc_type == .mbc2) {
            const offset = (addr - 0xA000) & 0x1FF;
            self.ram[offset] = val & 0x0F;
            return;
        }

        const bank: u32 = if (self.info.mbc_type == .mbc1 and !self.mbc1_mode)
            0
        else
            self.ram_bank;

        const offset = bank * 0x2000 + (addr - 0xA000);
        if (offset < self.ram.len) {
            self.ram[offset] = val;
        }
    }

    // MBC1 write handler
    fn writeMbc1(self: *Cartridge, addr: u16, val: u8) void {
        switch (addr) {
            0x0000...0x1FFF => self.ram_enabled = (val & 0x0F) == 0x0A,
            0x2000...0x3FFF => {
                var bank = val & 0x1F;
                if (bank == 0) bank = 1;
                self.rom_bank = bank;
            },
            0x4000...0x5FFF => self.ram_bank = val & 0x03,
            0x6000...0x7FFF => self.mbc1_mode = (val & 1) != 0,
            else => {},
        }
    }

    // MBC2 write handler
    fn writeMbc2(self: *Cartridge, addr: u16, val: u8) void {
        switch (addr) {
            0x0000...0x3FFF => {
                if (addr & 0x0100 == 0) {
                    self.ram_enabled = (val & 0x0F) == 0x0A;
                } else {
                    var bank = val & 0x0F;
                    if (bank == 0) bank = 1;
                    self.rom_bank = bank;
                }
            },
            else => {},
        }
    }

    // MBC3 write handler
    fn writeMbc3(self: *Cartridge, addr: u16, val: u8) void {
        switch (addr) {
            0x0000...0x1FFF => self.ram_enabled = (val & 0x0F) == 0x0A,
            0x2000...0x3FFF => {
                var bank = val & 0x7F;
                if (bank == 0) bank = 1;
                self.rom_bank = bank;
            },
            0x4000...0x5FFF => {
                if (val <= 0x03) {
                    self.ram_bank = val;
                    self.rtc_enabled = false;
                } else if (val >= 0x08 and val <= 0x0C) {
                    self.rtc_register = val;
                    self.rtc_enabled = true;
                }
            },
            0x6000...0x7FFF => {
                // Latch clock data
                if (!self.rtc_latch_written and val == 0x00) {
                    self.rtc_latch_written = true;
                } else if (self.rtc_latch_written and val == 0x01) {
                    self.rtc_latched = self.rtc;
                    self.rtc_latch_written = false;
                } else {
                    self.rtc_latch_written = false;
                }
            },
            else => {},
        }
    }

    // MBC5 write handler
    fn writeMbc5(self: *Cartridge, addr: u16, val: u8) void {
        switch (addr) {
            0x0000...0x1FFF => self.ram_enabled = (val & 0x0F) == 0x0A,
            0x2000...0x2FFF => self.rom_bank = (self.rom_bank & 0x100) | val,
            0x3000...0x3FFF => self.rom_bank = (self.rom_bank & 0xFF) | (@as(u16, val & 1) << 8),
            0x4000...0x5FFF => self.ram_bank = val & 0x0F,
            else => {},
        }
    }

    // RTC read
    fn readRtc(self: *const Cartridge) u8 {
        return switch (self.rtc_register) {
            0x08 => self.rtc_latched.seconds,
            0x09 => self.rtc_latched.minutes,
            0x0A => self.rtc_latched.hours,
            0x0B => self.rtc_latched.days_low,
            0x0C => self.rtc_latched.days_high,
            else => 0xFF,
        };
    }

    // RTC write
    fn writeRtc(self: *Cartridge, val: u8) void {
        switch (self.rtc_register) {
            0x08 => self.rtc.seconds = val & 0x3F,
            0x09 => self.rtc.minutes = val & 0x3F,
            0x0A => self.rtc.hours = val & 0x1F,
            0x0B => self.rtc.days_low = val,
            0x0C => self.rtc.days_high = val & 0xC1,
            else => {},
        }
    }

    /// Load save file
    pub fn loadSave(self: *Cartridge, path: []const u8) !void {
        if (!self.info.has_battery or self.ram.len == 0) return;

        // Store path for saving later (even if load fails)
        self.save_path = try self.allocator.dupe(u8, path);

        // Try to load existing save (ignore if doesn't exist)
        const file = std.fs.cwd().openFile(path, .{}) catch return;
        defer file.close();
        _ = file.readAll(self.ram) catch return;
    }

    /// Save RAM to file
    pub fn saveSram(self: *const Cartridge) !void {
        if (!self.info.has_battery or self.ram.len == 0) return;
        const path = self.save_path orelse return;

        const file = try std.fs.cwd().createFile(path, .{});
        defer file.close();
        try file.writeAll(self.ram);
    }

    /// Get title as string slice
    pub fn getTitle(self: *const Cartridge) []const u8 {
        var len: usize = 0;
        for (self.info.title) |c| {
            if (c == 0) break;
            len += 1;
        }
        return self.info.title[0..len];
    }
};

/// RTC registers for MBC3
pub const RtcRegisters = struct {
    seconds: u8 = 0,
    minutes: u8 = 0,
    hours: u8 = 0,
    days_low: u8 = 0,
    days_high: u8 = 0, // bit 0 = day counter MSB, bit 6 = halt, bit 7 = day overflow
};
