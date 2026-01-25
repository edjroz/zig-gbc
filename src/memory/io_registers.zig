//! Central I/O Registers - Single Source of Truth
//! All I/O state lives here. Components hold *IoRegisters references.

const std = @import("std");

/// Interrupt types
pub const Interrupt = enum(u3) {
    vblank = 0,
    lcd_stat = 1,
    timer = 2,
    serial = 3,
    joypad = 4,
};

/// Interrupt flags (used for both IF and IE)
pub const InterruptFlags = packed struct(u8) {
    vblank: bool = false,
    lcd_stat: bool = false,
    timer: bool = false,
    serial: bool = false,
    joypad: bool = false,
    _unused: u3 = 0,

    pub fn set(self: *InterruptFlags, int: Interrupt) void {
        const mask = @as(u8, 1) << @intFromEnum(int);
        const ptr: *u8 = @ptrCast(self);
        ptr.* |= mask;
    }

    pub fn clear(self: *InterruptFlags, int: Interrupt) void {
        const mask = ~(@as(u8, 1) << @intFromEnum(int));
        const ptr: *u8 = @ptrCast(self);
        ptr.* &= mask;
    }

    pub fn isSet(self: InterruptFlags, int: Interrupt) bool {
        const val: u8 = @bitCast(self);
        return (val & (@as(u8, 1) << @intFromEnum(int))) != 0;
    }

    pub fn toU8(self: InterruptFlags) u8 {
        return @bitCast(self);
    }

    pub fn fromU8(val: u8) InterruptFlags {
        return @bitCast(val);
    }
};

/// LCDC register (FF40)
pub const LcdControl = packed struct(u8) {
    bg_window_enable: bool = true,
    obj_enable: bool = false,
    obj_size: bool = false, // false = 8x8, true = 8x16
    bg_tile_map: bool = false, // false = 9800-9BFF, true = 9C00-9FFF
    bg_window_tile_data: bool = true, // false = 8800-97FF (signed), true = 8000-8FFF (unsigned)
    window_enable: bool = false,
    window_tile_map: bool = false, // false = 9800-9BFF, true = 9C00-9FFF
    lcd_enable: bool = true,

    pub fn toU8(self: LcdControl) u8 {
        return @bitCast(self);
    }

    pub fn fromU8(val: u8) LcdControl {
        return @bitCast(val);
    }
};

/// STAT register (FF41)
pub const LcdStatus = packed struct(u8) {
    mode: u2 = 0, // 0=HBlank, 1=VBlank, 2=OAM, 3=Transfer
    lyc_eq_ly: bool = false,
    hblank_int: bool = false,
    vblank_int: bool = false,
    oam_int: bool = false,
    lyc_int: bool = false,
    _unused: u1 = 1,

    pub fn toU8(self: LcdStatus) u8 {
        return @bitCast(self);
    }

    pub fn fromU8(val: u8) LcdStatus {
        var stat: LcdStatus = @bitCast(val);
        stat._unused = 1; // Bit 7 always reads as 1
        return stat;
    }
};

/// Timer control (FF07)
pub const TimerControl = packed struct(u8) {
    clock_select: u2 = 0, // 00=4096Hz, 01=262144Hz, 10=65536Hz, 11=16384Hz
    enable: bool = false,
    _unused: u5 = 0,

    pub fn toU8(self: TimerControl) u8 {
        return @bitCast(self);
    }

    pub fn fromU8(val: u8) TimerControl {
        return @bitCast(val);
    }

    /// Get the bit position in DIV counter that triggers TIMA increment
    pub fn getDivBit(self: TimerControl) u4 {
        return switch (self.clock_select) {
            0 => 9, // 4096 Hz (CPU/1024)
            1 => 3, // 262144 Hz (CPU/16)
            2 => 5, // 65536 Hz (CPU/64)
            3 => 7, // 16384 Hz (CPU/256)
        };
    }
};

/// Joypad register (FF00)
pub const JoypadReg = packed struct(u8) {
    right_or_a: bool = true,
    left_or_b: bool = true,
    up_or_select: bool = true,
    down_or_start: bool = true,
    select_dpad: bool = true,
    select_buttons: bool = true,
    _unused: u2 = 3,

    pub fn toU8(self: JoypadReg) u8 {
        return @bitCast(self);
    }

    pub fn fromU8(val: u8) JoypadReg {
        return @bitCast(val);
    }
};

/// GBC speed switch register (FF4D)
pub const SpeedSwitch = packed struct(u8) {
    prepare_switch: bool = false,
    _unused: u6 = 0,
    current_speed: bool = false, // false = normal, true = double

    pub fn toU8(self: SpeedSwitch) u8 {
        return @bitCast(self);
    }

    pub fn fromU8(val: u8) SpeedSwitch {
        return @bitCast(val);
    }
};

/// GBC HDMA control (FF55)
pub const HdmaControl = packed struct(u8) {
    length: u7 = 0x7F, // (length + 1) * 16 bytes
    mode: bool = false, // false = GDMA, true = HDMA

    pub fn toU8(self: HdmaControl) u8 {
        return @bitCast(self);
    }

    pub fn fromU8(val: u8) HdmaControl {
        return @bitCast(val);
    }
};

/// Central I/O state - single source of truth for all I/O registers
pub const IoRegisters = struct {
    // Interrupts
    interrupt_flag: InterruptFlags = .{},
    interrupt_enable: InterruptFlags = .{},
    ime: bool = false,
    ime_scheduled: bool = false, // EI enables IME after next instruction

    // Timer (internal 16-bit counter, upper 8 bits exposed as DIV)
    div_counter: u16 = 0xABCC, // Internal counter, DIV = upper byte
    tima: u8 = 0, // Timer counter (FF05)
    tma: u8 = 0, // Timer modulo (FF06)
    tac: TimerControl = .{}, // Timer control (FF07)
    tima_reload_scheduled: bool = false, // TIMA overflow schedules reload
    tima_overflow_cycle: bool = false, // Currently in overflow cycle

    // PPU
    lcdc: LcdControl = .{}, // FF40
    stat: LcdStatus = .{}, // FF41
    scy: u8 = 0, // FF42 - Scroll Y
    scx: u8 = 0, // FF43 - Scroll X
    ly: u8 = 0, // FF44 - Current scanline
    lyc: u8 = 0, // FF45 - LY compare
    wy: u8 = 0, // FF4A - Window Y
    wx: u8 = 0, // FF4B - Window X

    // DMG Palettes
    bgp: u8 = 0xFC, // FF47 - Background palette
    obp0: u8 = 0xFF, // FF48 - Object palette 0
    obp1: u8 = 0xFF, // FF49 - Object palette 1

    // DMA
    dma: u8 = 0xFF, // FF46 - OAM DMA source (high byte)
    dma_active: bool = false,
    dma_byte: u8 = 0,

    // GBC Color Palettes
    bcps: u8 = 0, // FF68 - Background palette index
    bcpd: [64]u8 = [_]u8{0xFF} ** 64, // Background palette data
    ocps: u8 = 0, // FF6A - Object palette index
    ocpd: [64]u8 = [_]u8{0xFF} ** 64, // Object palette data

    // GBC Banking
    vbk: u8 = 0, // FF4F - VRAM bank
    svbk: u8 = 1, // FF70 - WRAM bank (1-7, 0 maps to 1)

    // GBC Speed
    key1: SpeedSwitch = .{}, // FF4D

    // GBC HDMA
    hdma1: u8 = 0xFF, // FF51 - Source high
    hdma2: u8 = 0xFF, // FF52 - Source low
    hdma3: u8 = 0xFF, // FF53 - Dest high
    hdma4: u8 = 0xFF, // FF54 - Dest low
    hdma5: HdmaControl = .{}, // FF55 - Control
    hdma_active: bool = false,
    hdma_src: u16 = 0,
    hdma_dst: u16 = 0,
    hdma_remaining: u16 = 0,

    // Joypad
    joyp: JoypadReg = .{}, // FF00
    button_states: JoypadState = .{},

    // Serial (stub)
    sb: u8 = 0, // FF01 - Serial data
    sc: u8 = 0, // FF02 - Serial control

    // Sound control (managed by APU but readable here)
    nr50: u8 = 0x77, // FF24 - Channel control
    nr51: u8 = 0xF3, // FF25 - Sound panning
    nr52: u8 = 0xF1, // FF26 - Sound on/off

    // GBC mode flag (set during ROM loading)
    gbc_mode: bool = false,

    /// Request an interrupt
    pub fn requestInterrupt(self: *IoRegisters, int: Interrupt) void {
        self.interrupt_flag.set(int);
    }

    /// Get pending interrupts (IF & IE)
    pub fn getPendingInterrupts(self: *const IoRegisters) u8 {
        return self.interrupt_flag.toU8() & self.interrupt_enable.toU8() & 0x1F;
    }

    /// Check if any interrupt is pending
    pub fn hasInterrupt(self: *const IoRegisters) bool {
        return self.getPendingInterrupts() != 0;
    }

    /// Get highest priority pending interrupt
    pub fn getHighestInterrupt(self: *const IoRegisters) ?Interrupt {
        const pending = self.getPendingInterrupts();
        if (pending == 0) return null;
        // Priority: VBlank > LCD STAT > Timer > Serial > Joypad
        const trailing = @ctz(pending);
        return @enumFromInt(trailing);
    }

    /// Read I/O register
    pub fn read(self: *const IoRegisters, addr: u16) u8 {
        return switch (addr) {
            0xFF00 => self.readJoypad(),
            0xFF01 => self.sb,
            0xFF02 => self.sc | 0x7E,
            0xFF04 => @truncate(self.div_counter >> 8),
            0xFF05 => self.tima,
            0xFF06 => self.tma,
            0xFF07 => self.tac.toU8() | 0xF8,
            0xFF0F => self.interrupt_flag.toU8() | 0xE0,
            0xFF40 => self.lcdc.toU8(),
            0xFF41 => self.stat.toU8() | 0x80,
            0xFF42 => self.scy,
            0xFF43 => self.scx,
            0xFF44 => self.ly,
            0xFF45 => self.lyc,
            0xFF46 => self.dma,
            0xFF47 => self.bgp,
            0xFF48 => self.obp0,
            0xFF49 => self.obp1,
            0xFF4A => self.wy,
            0xFF4B => self.wx,
            0xFF4D => if (self.gbc_mode) self.key1.toU8() | 0x7E else 0xFF,
            0xFF4F => if (self.gbc_mode) self.vbk | 0xFE else 0xFF,
            0xFF68 => if (self.gbc_mode) self.bcps | 0x40 else 0xFF,
            0xFF69 => if (self.gbc_mode) self.bcpd[self.bcps & 0x3F] else 0xFF,
            0xFF6A => if (self.gbc_mode) self.ocps | 0x40 else 0xFF,
            0xFF6B => if (self.gbc_mode) self.ocpd[self.ocps & 0x3F] else 0xFF,
            0xFF70 => if (self.gbc_mode) self.svbk | 0xF8 else 0xFF,
            0xFFFF => self.interrupt_enable.toU8(),
            else => 0xFF,
        };
    }

    /// Write I/O register (returns true if LCD was turned off)
    pub fn write(self: *IoRegisters, addr: u16, val: u8) bool {
        var lcd_turned_off = false;
        switch (addr) {
            0xFF00 => {
                // Only bits 4-5 are writable
                self.joyp = JoypadReg.fromU8((val & 0x30) | (self.joyp.toU8() & 0xCF));
            },
            0xFF01 => self.sb = val,
            0xFF02 => self.sc = val,
            0xFF04 => {
                // Writing any value resets DIV to 0
                // Check for falling edge that might trigger TIMA
                self.handleDivReset();
                self.div_counter = 0;
            },
            0xFF05 => {
                // Writing to TIMA during reload cycle is ignored
                if (!self.tima_reload_scheduled) {
                    self.tima = val;
                }
            },
            0xFF06 => self.tma = val,
            0xFF07 => {
                const old_tac = self.tac;
                self.tac = TimerControl.fromU8(val);
                // Handle glitch when changing TAC
                self.handleTacChange(old_tac);
            },
            0xFF0F => self.interrupt_flag = InterruptFlags.fromU8(val),
            0xFF40 => {
                const old_enabled = self.lcdc.lcd_enable;
                self.lcdc = LcdControl.fromU8(val);
                if (old_enabled and !self.lcdc.lcd_enable) {
                    lcd_turned_off = true;
                }
            },
            0xFF41 => {
                // Mode and LYC=LY are read-only
                const new_stat = LcdStatus.fromU8(val);
                self.stat.hblank_int = new_stat.hblank_int;
                self.stat.vblank_int = new_stat.vblank_int;
                self.stat.oam_int = new_stat.oam_int;
                self.stat.lyc_int = new_stat.lyc_int;
            },
            0xFF42 => self.scy = val,
            0xFF43 => self.scx = val,
            0xFF44 => {}, // LY is read-only
            0xFF45 => self.lyc = val,
            0xFF46 => {
                self.dma = val;
                self.dma_active = true;
                self.dma_byte = 0;
            },
            0xFF47 => self.bgp = val,
            0xFF48 => self.obp0 = val,
            0xFF49 => self.obp1 = val,
            0xFF4A => self.wy = val,
            0xFF4B => self.wx = val,
            0xFF4D => if (self.gbc_mode) {
                self.key1.prepare_switch = (val & 1) != 0;
            },
            0xFF4F => if (self.gbc_mode) {
                self.vbk = val & 1;
            },
            0xFF51 => if (self.gbc_mode) {
                self.hdma1 = val;
            },
            0xFF52 => if (self.gbc_mode) {
                self.hdma2 = val & 0xF0;
            },
            0xFF53 => if (self.gbc_mode) {
                self.hdma3 = val & 0x1F;
            },
            0xFF54 => if (self.gbc_mode) {
                self.hdma4 = val & 0xF0;
            },
            0xFF55 => if (self.gbc_mode) {
                self.startHdma(val);
            },
            0xFF68 => if (self.gbc_mode) {
                self.bcps = val;
            },
            0xFF69 => if (self.gbc_mode) {
                self.bcpd[self.bcps & 0x3F] = val;
                if (self.bcps & 0x80 != 0) {
                    self.bcps = (self.bcps & 0x80) | ((self.bcps + 1) & 0x3F);
                }
            },
            0xFF6A => if (self.gbc_mode) {
                self.ocps = val;
            },
            0xFF6B => if (self.gbc_mode) {
                self.ocpd[self.ocps & 0x3F] = val;
                if (self.ocps & 0x80 != 0) {
                    self.ocps = (self.ocps & 0x80) | ((self.ocps + 1) & 0x3F);
                }
            },
            0xFF70 => if (self.gbc_mode) {
                self.svbk = if (val & 0x07 == 0) 1 else (val & 0x07);
            },
            0xFFFF => self.interrupt_enable = InterruptFlags.fromU8(val),
            else => {},
        }
        return lcd_turned_off;
    }

    /// Handle DIV reset (check for falling edge on timer bit)
    fn handleDivReset(self: *IoRegisters) void {
        if (!self.tac.enable) return;
        const bit = self.tac.getDivBit();
        const old_bit = (self.div_counter >> bit) & 1;
        if (old_bit == 1) {
            // Falling edge - increment TIMA
            self.incrementTima();
        }
    }

    /// Handle TAC change (can cause spurious TIMA increment)
    fn handleTacChange(self: *IoRegisters, old_tac: TimerControl) void {
        const old_bit_pos = old_tac.getDivBit();
        const old_bit = (self.div_counter >> old_bit_pos) & 1;
        const old_enabled = old_tac.enable;

        // If going from enabled to disabled while bit was high, increment TIMA
        if (old_enabled and !self.tac.enable and old_bit == 1) {
            self.incrementTima();
            return;
        }

        // If changing clock while enabled
        if (self.tac.enable and old_enabled) {
            const new_bit_pos = self.tac.getDivBit();
            const new_bit = (self.div_counter >> new_bit_pos) & 1;
            if (old_bit == 1 and new_bit == 0) {
                self.incrementTima();
            }
        }
    }

    /// Increment TIMA (with overflow handling)
    fn incrementTima(self: *IoRegisters) void {
        const result = @addWithOverflow(self.tima, 1);
        self.tima = result[0];
        if (result[1] != 0) {
            self.tima_reload_scheduled = true;
        }
    }

    /// Read joypad register
    fn readJoypad(self: *const IoRegisters) u8 {
        var result: u8 = 0xCF; // Bits 6-7 unused, bits 0-3 high by default

        if (!self.joyp.select_dpad) {
            if (self.button_states.right) result &= ~@as(u8, 0x01);
            if (self.button_states.left) result &= ~@as(u8, 0x02);
            if (self.button_states.up) result &= ~@as(u8, 0x04);
            if (self.button_states.down) result &= ~@as(u8, 0x08);
        }

        if (!self.joyp.select_buttons) {
            if (self.button_states.a) result &= ~@as(u8, 0x01);
            if (self.button_states.b) result &= ~@as(u8, 0x02);
            if (self.button_states.select) result &= ~@as(u8, 0x04);
            if (self.button_states.start) result &= ~@as(u8, 0x08);
        }

        // Preserve select bits
        result = (result & 0xCF) | (self.joyp.toU8() & 0x30);
        return result;
    }

    /// Start HDMA transfer
    fn startHdma(self: *IoRegisters, val: u8) void {
        self.hdma5 = HdmaControl.fromU8(val);

        if (self.hdma_active and !self.hdma5.mode) {
            // Cancel HDMA
            self.hdma_active = false;
            self.hdma5 = HdmaControl.fromU8(0xFF);
            return;
        }

        self.hdma_src = (@as(u16, self.hdma1) << 8) | self.hdma2;
        self.hdma_dst = 0x8000 | ((@as(u16, self.hdma3) << 8) | self.hdma4);
        self.hdma_remaining = (@as(u16, self.hdma5.length) + 1) * 16;
        self.hdma_active = true;
    }
};

/// Joypad button state
pub const JoypadState = struct {
    a: bool = false,
    b: bool = false,
    select: bool = false,
    start: bool = false,
    right: bool = false,
    left: bool = false,
    up: bool = false,
    down: bool = false,
};
