//! Memory Management Unit
//! Routes memory accesses to appropriate components using typed references.

const std = @import("std");
const IoRegisters = @import("io_registers.zig").IoRegisters;
const Cartridge = @import("cartridge.zig").Cartridge;

/// Forward declarations for components that will be wired in later
pub const Ppu = @import("../graphics/ppu.zig").Ppu;
pub const Apu = @import("../audio/apu.zig").Apu;

/// Memory Management Unit
pub const Mmu = struct {
    /// Typed references (no callbacks, no anyopaque)
    io: *IoRegisters,
    cartridge: *Cartridge,
    ppu: ?*Ppu = null,
    apu: ?*Apu = null,

    /// Memory regions
    vram: [2][0x2000]u8 = .{[_]u8{0} ** 0x2000} ** 2, // 2 banks for GBC
    wram: [8][0x1000]u8 = .{[_]u8{0} ** 0x1000} ** 8, // 8 banks for GBC
    oam: [0xA0]u8 = [_]u8{0} ** 0xA0,
    hram: [0x7F]u8 = [_]u8{0} ** 0x7F,

    /// DMA state
    oam_dma_active: bool = false,
    oam_dma_cycles: u16 = 0,

    pub fn init(io: *IoRegisters, cartridge: *Cartridge) Mmu {
        return Mmu{
            .io = io,
            .cartridge = cartridge,
        };
    }

    /// Wire PPU after creation
    pub fn setPpu(self: *Mmu, ppu: *Ppu) void {
        self.ppu = ppu;
    }

    /// Wire APU after creation
    pub fn setApu(self: *Mmu, apu: *Apu) void {
        self.apu = apu;
    }

    /// Read byte from memory
    pub fn read(self: *const Mmu, addr: u16) u8 {
        return switch (addr) {
            // ROM
            0x0000...0x7FFF => self.cartridge.readRom(addr),

            // VRAM (banked in GBC mode)
            0x8000...0x9FFF => blk: {
                // During mode 3, VRAM is inaccessible
                if (self.io.lcdc.lcd_enable and self.io.stat.mode == 3) {
                    break :blk 0xFF;
                }
                const bank = if (self.io.gbc_mode) self.io.vbk & 1 else 0;
                break :blk self.vram[bank][addr - 0x8000];
            },

            // External RAM
            0xA000...0xBFFF => self.cartridge.readRam(addr),

            // WRAM bank 0
            0xC000...0xCFFF => self.wram[0][addr - 0xC000],

            // WRAM bank 1-7 (switchable in GBC mode)
            0xD000...0xDFFF => blk: {
                const bank = if (self.io.gbc_mode) self.io.svbk else 1;
                break :blk self.wram[bank][addr - 0xD000];
            },

            // Echo RAM (mirror of C000-DDFF)
            0xE000...0xFDFF => self.read(addr - 0x2000),

            // OAM
            0xFE00...0xFE9F => blk: {
                // During mode 2 and 3, OAM is inaccessible
                if (self.io.lcdc.lcd_enable and (self.io.stat.mode == 2 or self.io.stat.mode == 3)) {
                    break :blk 0xFF;
                }
                break :blk self.oam[addr - 0xFE00];
            },

            // Unusable
            0xFEA0...0xFEFF => 0xFF,

            // I/O Registers
            0xFF00...0xFF7F => self.readIo(addr),

            // HRAM
            0xFF80...0xFFFE => self.hram[addr - 0xFF80],

            // IE register
            0xFFFF => self.io.read(0xFFFF),
        };
    }

    /// Write byte to memory
    pub fn write(self: *Mmu, addr: u16, val: u8) void {
        switch (addr) {
            // ROM (MBC registers)
            0x0000...0x7FFF => self.cartridge.writeRom(addr, val),

            // VRAM
            0x8000...0x9FFF => {
                // During mode 3, VRAM writes are ignored
                if (self.io.lcdc.lcd_enable and self.io.stat.mode == 3) return;
                const bank = if (self.io.gbc_mode) self.io.vbk & 1 else 0;
                self.vram[bank][addr - 0x8000] = val;
            },

            // External RAM
            0xA000...0xBFFF => self.cartridge.writeRam(addr, val),

            // WRAM bank 0
            0xC000...0xCFFF => self.wram[0][addr - 0xC000] = val,

            // WRAM bank 1-7
            0xD000...0xDFFF => {
                const bank = if (self.io.gbc_mode) self.io.svbk else 1;
                self.wram[bank][addr - 0xD000] = val;
            },

            // Echo RAM
            0xE000...0xFDFF => self.write(addr - 0x2000, val),

            // OAM
            0xFE00...0xFE9F => {
                if (self.io.lcdc.lcd_enable and (self.io.stat.mode == 2 or self.io.stat.mode == 3)) return;
                self.oam[addr - 0xFE00] = val;
            },

            // Unusable
            0xFEA0...0xFEFF => {},

            // I/O Registers
            0xFF00...0xFF7F => self.writeIo(addr, val),

            // HRAM
            0xFF80...0xFFFE => self.hram[addr - 0xFF80] = val,

            // IE register
            0xFFFF => _ = self.io.write(0xFFFF, val),
        }
    }

    /// Read from I/O range (0xFF00-0xFF7F)
    fn readIo(self: *const Mmu, addr: u16) u8 {
        return switch (addr) {
            // APU registers
            0xFF10...0xFF26 => if (self.apu) |apu| apu.read(addr) else 0xFF,
            0xFF30...0xFF3F => if (self.apu) |apu| apu.readWaveRam(addr) else 0xFF,

            // Everything else goes to IoRegisters
            else => self.io.read(addr),
        };
    }

    /// Write to I/O range (0xFF00-0xFF7F)
    fn writeIo(self: *Mmu, addr: u16, val: u8) void {
        switch (addr) {
            // APU registers
            0xFF10...0xFF26 => if (self.apu) |apu| apu.write(addr, val),
            0xFF30...0xFF3F => if (self.apu) |apu| apu.writeWaveRam(addr, val),

            // LCD control - check if LCD was turned off
            0xFF40 => {
                const lcd_off = self.io.write(addr, val);
                if (lcd_off) {
                    if (self.ppu) |ppu| ppu.lcdOff();
                }
            },

            // Everything else
            else => _ = self.io.write(addr, val),
        }
    }

    /// Read 16-bit value (little endian)
    pub fn read16(self: *const Mmu, addr: u16) u16 {
        const lo: u16 = self.read(addr);
        const hi: u16 = self.read(addr +% 1);
        return (hi << 8) | lo;
    }

    /// Write 16-bit value (little endian)
    pub fn write16(self: *Mmu, addr: u16, val: u16) void {
        self.write(addr, @truncate(val));
        self.write(addr +% 1, @truncate(val >> 8));
    }

    /// Perform one OAM DMA cycle (called every M-cycle during DMA)
    pub fn tickOamDma(self: *Mmu) void {
        if (!self.io.dma_active) return;

        if (self.io.dma_byte < 160) {
            const src_addr: u16 = (@as(u16, self.io.dma) << 8) | self.io.dma_byte;
            const byte = self.read(src_addr);
            self.oam[self.io.dma_byte] = byte;
            self.io.dma_byte += 1;
        }

        if (self.io.dma_byte >= 160) {
            self.io.dma_active = false;
        }
    }

    /// Perform HDMA transfer (16 bytes per H-blank in HDMA mode, all at once in GDMA)
    pub fn tickHdma(self: *Mmu, is_hblank: bool) bool {
        if (!self.io.hdma_active) return false;

        // GDMA transfers all at once, HDMA transfers 16 bytes per H-blank
        if (self.io.hdma5.mode and !is_hblank) return false;

        const bytes_to_transfer: u16 = if (self.io.hdma5.mode) 16 else self.io.hdma_remaining;

        var transferred: u16 = 0;
        while (transferred < bytes_to_transfer and self.io.hdma_remaining > 0) {
            const src = self.io.hdma_src +% transferred;
            const dst = self.io.hdma_dst +% transferred;

            // Source must be in ROM or RAM, destination in VRAM
            const byte = self.read(src);
            const bank = if (self.io.gbc_mode) self.io.vbk & 1 else 0;
            self.vram[bank][(dst - 0x8000) & 0x1FFF] = byte;

            transferred += 1;
            self.io.hdma_remaining -= 1;
        }

        self.io.hdma_src +%= transferred;
        self.io.hdma_dst +%= transferred;

        if (self.io.hdma_remaining == 0) {
            self.io.hdma_active = false;
            self.io.hdma5 = @import("io_registers.zig").HdmaControl.fromU8(0xFF);
            return false;
        }

        // Update remaining length in HDMA5
        self.io.hdma5.length = @truncate((self.io.hdma_remaining / 16) - 1);

        return self.io.hdma5.mode; // Return true if more HDMA blocks pending
    }
};
