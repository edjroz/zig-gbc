//! Audio Processing Unit
//! Coordinates all sound channels and generates audio samples

const std = @import("std");
const IoRegisters = @import("../memory/io_registers.zig").IoRegisters;
const channels = @import("channels.zig");

pub const SAMPLE_RATE: u32 = 44100;
pub const BUFFER_SIZE: usize = 2048;

const CPU_CLOCK: u32 = 4194304;
const FRAME_SEQUENCER_RATE: u32 = 512;
const SAMPLE_PERIOD: u32 = CPU_CLOCK / SAMPLE_RATE;

pub const Apu = struct {
    io: *IoRegisters,

    // Channels
    ch1: channels.Channel1 = .{},
    ch2: channels.Channel2 = .{},
    ch3: channels.Channel3 = .{},
    ch4: channels.Channel4 = .{},

    // Control registers
    nr50: u8 = 0x77, // Channel control / Volume
    nr51: u8 = 0xF3, // Sound panning
    nr52: u8 = 0xF1, // Sound on/off

    // Frame sequencer
    frame_sequencer: u32 = 0,
    frame_sequencer_step: u3 = 0,

    // Sample generation
    sample_counter: u32 = 0,

    // Audio buffer
    buffer: [BUFFER_SIZE]i16 = [_]i16{0} ** BUFFER_SIZE,
    buffer_pos: usize = 0,

    pub fn init(io: *IoRegisters) Apu {
        return Apu{ .io = io };
    }

    /// Tick APU by given number of T-cycles
    pub fn tick(self: *Apu, cycles: u32) void {
        if (!self.isEnabled()) return;

        var i: u32 = 0;
        while (i < cycles) : (i += 1) {
            // Tick frame sequencer (512 Hz)
            self.frame_sequencer += 1;
            if (self.frame_sequencer >= CPU_CLOCK / FRAME_SEQUENCER_RATE) {
                self.frame_sequencer = 0;
                self.tickFrameSequencer();
            }

            // Tick channels
            self.ch1.tick();
            self.ch2.tick();
            self.ch3.tick();
            self.ch4.tick();

            // Generate sample
            self.sample_counter += 1;
            if (self.sample_counter >= SAMPLE_PERIOD) {
                self.sample_counter -= SAMPLE_PERIOD;
                self.generateSample();
            }
        }
    }

    fn tickFrameSequencer(self: *Apu) void {
        switch (self.frame_sequencer_step) {
            0 => {
                // Length counter
                self.ch1.tickLength();
                self.ch2.tickLength();
                self.ch3.tickLength();
                self.ch4.tickLength();
            },
            1 => {},
            2 => {
                // Length counter + sweep
                self.ch1.tickLength();
                self.ch2.tickLength();
                self.ch3.tickLength();
                self.ch4.tickLength();
                self.ch1.tickSweep();
            },
            3 => {},
            4 => {
                // Length counter
                self.ch1.tickLength();
                self.ch2.tickLength();
                self.ch3.tickLength();
                self.ch4.tickLength();
            },
            5 => {},
            6 => {
                // Length counter + sweep
                self.ch1.tickLength();
                self.ch2.tickLength();
                self.ch3.tickLength();
                self.ch4.tickLength();
                self.ch1.tickSweep();
            },
            7 => {
                // Volume envelope
                self.ch1.tickEnvelope();
                self.ch2.tickEnvelope();
                self.ch4.tickEnvelope();
            },
        }

        self.frame_sequencer_step +%= 1;
    }

    fn generateSample(self: *Apu) void {
        const ch1_sample = self.ch1.getSample();
        const ch2_sample = self.ch2.getSample();
        const ch3_sample = self.ch3.getSample();
        const ch4_sample = self.ch4.getSample();

        // Mix left channel
        var left: i32 = 0;
        if (self.nr51 & 0x10 != 0) left += ch1_sample;
        if (self.nr51 & 0x20 != 0) left += ch2_sample;
        if (self.nr51 & 0x40 != 0) left += ch3_sample;
        if (self.nr51 & 0x80 != 0) left += ch4_sample;

        // Mix right channel
        var right: i32 = 0;
        if (self.nr51 & 0x01 != 0) right += ch1_sample;
        if (self.nr51 & 0x02 != 0) right += ch2_sample;
        if (self.nr51 & 0x04 != 0) right += ch3_sample;
        if (self.nr51 & 0x08 != 0) right += ch4_sample;

        // Apply volume (0-7 maps to 1-8)
        const left_vol: i32 = ((self.nr50 >> 4) & 0x07) + 1;
        const right_vol: i32 = (self.nr50 & 0x07) + 1;

        left = (left * left_vol) >> 2;
        right = (right * right_vol) >> 2;

        // Scale to 16-bit range
        const left_16: i16 = @truncate(std.math.clamp(left * 256, -32768, 32767));
        const right_16: i16 = @truncate(std.math.clamp(right * 256, -32768, 32767));

        // Interleaved stereo
        if (self.buffer_pos < BUFFER_SIZE - 1) {
            self.buffer[self.buffer_pos] = left_16;
            self.buffer[self.buffer_pos + 1] = right_16;
            self.buffer_pos += 2;
        }
    }

    /// Get audio buffer and reset position
    pub fn getBuffer(self: *Apu) []const i16 {
        const len = self.buffer_pos;
        self.buffer_pos = 0;
        return self.buffer[0..len];
    }

    /// Check if samples are available
    pub fn hasSamples(self: *const Apu) bool {
        return self.buffer_pos >= BUFFER_SIZE / 2;
    }

    fn isEnabled(self: *const Apu) bool {
        return (self.nr52 & 0x80) != 0;
    }

    /// Read APU register
    pub fn read(self: *const Apu, addr: u16) u8 {
        return switch (addr) {
            0xFF10 => self.ch1.nr10 | 0x80,
            0xFF11 => self.ch1.nr11 | 0x3F,
            0xFF12 => self.ch1.nr12,
            0xFF13 => 0xFF, // Write-only
            0xFF14 => self.ch1.nr14 | 0xBF,
            0xFF16 => self.ch2.nr21 | 0x3F,
            0xFF17 => self.ch2.nr22,
            0xFF18 => 0xFF,
            0xFF19 => self.ch2.nr24 | 0xBF,
            0xFF1A => self.ch3.nr30 | 0x7F,
            0xFF1B => 0xFF,
            0xFF1C => self.ch3.nr32 | 0x9F,
            0xFF1D => 0xFF,
            0xFF1E => self.ch3.nr34 | 0xBF,
            0xFF20 => 0xFF,
            0xFF21 => self.ch4.nr42,
            0xFF22 => self.ch4.nr43,
            0xFF23 => self.ch4.nr44 | 0xBF,
            0xFF24 => self.nr50,
            0xFF25 => self.nr51,
            0xFF26 => blk: {
                var val: u8 = self.nr52 & 0x80;
                if (self.ch1.enabled) val |= 0x01;
                if (self.ch2.enabled) val |= 0x02;
                if (self.ch3.enabled) val |= 0x04;
                if (self.ch4.enabled) val |= 0x08;
                break :blk val | 0x70;
            },
            else => 0xFF,
        };
    }

    /// Read wave RAM
    pub fn readWaveRam(self: *const Apu, addr: u16) u8 {
        const idx = addr - 0xFF30;
        return self.ch3.wave_ram[idx];
    }

    /// Write APU register
    pub fn write(self: *Apu, addr: u16, val: u8) void {
        if (!self.isEnabled() and addr != 0xFF26) {
            // When APU is off, only NR52 and length counters are writable
            if (addr == 0xFF11) self.ch1.length.setLength(val & 0x3F);
            if (addr == 0xFF16) self.ch2.length.setLength(val & 0x3F);
            if (addr == 0xFF1B) self.ch3.length.setLength(val);
            if (addr == 0xFF20) self.ch4.length.setLength(val & 0x3F);
            return;
        }

        switch (addr) {
            // Channel 1
            0xFF10 => {
                self.ch1.nr10 = val;
                // Disabling sweep negate after using it disables channel
                if (self.ch1.sweep.negate_used and (val & 0x08) == 0) {
                    self.ch1.enabled = false;
                }
            },
            0xFF11 => {
                self.ch1.nr11 = val;
                self.ch1.duty = @truncate(val >> 6);
                self.ch1.length.setLength(val & 0x3F);
            },
            0xFF12 => {
                self.ch1.nr12 = val;
                self.ch1.dac_enabled = (val & 0xF8) != 0;
                if (!self.ch1.dac_enabled) self.ch1.enabled = false;
            },
            0xFF13 => {
                self.ch1.nr13 = val;
                self.ch1.frequency = (self.ch1.frequency & 0x700) | val;
            },
            0xFF14 => {
                self.ch1.nr14 = val;
                self.ch1.frequency = (self.ch1.frequency & 0xFF) | (@as(u16, val & 0x07) << 8);
                self.ch1.length.enabled = (val & 0x40) != 0;
                if (val & 0x80 != 0) self.ch1.trigger();
            },

            // Channel 2
            0xFF16 => {
                self.ch2.nr21 = val;
                self.ch2.duty = @truncate(val >> 6);
                self.ch2.length.setLength(val & 0x3F);
            },
            0xFF17 => {
                self.ch2.nr22 = val;
                self.ch2.dac_enabled = (val & 0xF8) != 0;
                if (!self.ch2.dac_enabled) self.ch2.enabled = false;
            },
            0xFF18 => {
                self.ch2.nr23 = val;
                self.ch2.frequency = (self.ch2.frequency & 0x700) | val;
            },
            0xFF19 => {
                self.ch2.nr24 = val;
                self.ch2.frequency = (self.ch2.frequency & 0xFF) | (@as(u16, val & 0x07) << 8);
                self.ch2.length.enabled = (val & 0x40) != 0;
                if (val & 0x80 != 0) self.ch2.trigger();
            },

            // Channel 3
            0xFF1A => {
                self.ch3.nr30 = val;
                self.ch3.dac_enabled = (val & 0x80) != 0;
                if (!self.ch3.dac_enabled) self.ch3.enabled = false;
            },
            0xFF1B => {
                self.ch3.nr31 = val;
                self.ch3.length.setLength(val);
            },
            0xFF1C => {
                self.ch3.nr32 = val;
                self.ch3.volume_shift = @truncate((val >> 5) & 0x03);
            },
            0xFF1D => {
                self.ch3.nr33 = val;
                self.ch3.frequency = (self.ch3.frequency & 0x700) | val;
            },
            0xFF1E => {
                self.ch3.nr34 = val;
                self.ch3.frequency = (self.ch3.frequency & 0xFF) | (@as(u16, val & 0x07) << 8);
                self.ch3.length.enabled = (val & 0x40) != 0;
                if (val & 0x80 != 0) self.ch3.trigger();
            },

            // Channel 4
            0xFF20 => {
                self.ch4.nr41 = val;
                self.ch4.length.setLength(val & 0x3F);
            },
            0xFF21 => {
                self.ch4.nr42 = val;
                self.ch4.dac_enabled = (val & 0xF8) != 0;
                if (!self.ch4.dac_enabled) self.ch4.enabled = false;
            },
            0xFF22 => {
                self.ch4.nr43 = val;
                self.ch4.clock_shift = @truncate(val >> 4);
                self.ch4.width_mode = (val & 0x08) != 0;
                self.ch4.divisor_code = @truncate(val & 0x07);
            },
            0xFF23 => {
                self.ch4.nr44 = val;
                self.ch4.length.enabled = (val & 0x40) != 0;
                if (val & 0x80 != 0) self.ch4.trigger();
            },

            // Control
            0xFF24 => self.nr50 = val,
            0xFF25 => self.nr51 = val,
            0xFF26 => {
                const was_enabled = self.isEnabled();
                self.nr52 = (self.nr52 & 0x0F) | (val & 0x80);

                if (was_enabled and !self.isEnabled()) {
                    // APU turned off - reset all registers
                    self.resetRegisters();
                }
            },
            else => {},
        }
    }

    /// Write wave RAM
    pub fn writeWaveRam(self: *Apu, addr: u16, val: u8) void {
        const idx = addr - 0xFF30;
        self.ch3.wave_ram[idx] = val;
    }

    fn resetRegisters(self: *Apu) void {
        self.ch1 = .{};
        self.ch2 = .{};
        self.ch3 = .{};
        self.ch4 = .{};
        self.nr50 = 0;
        self.nr51 = 0;
    }
};
