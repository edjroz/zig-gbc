//! Sound Channels 1-4
//! Individual channel implementations for the APU

const std = @import("std");

/// Length counter (shared by all channels)
pub const LengthCounter = struct {
    counter: u16 = 0,
    enabled: bool = false,
    max_length: u16,

    pub fn init(max_length: u16) LengthCounter {
        return LengthCounter{ .max_length = max_length };
    }

    pub fn setLength(self: *LengthCounter, len: u8) void {
        self.counter = self.max_length - len;
    }

    pub fn tick(self: *LengthCounter) bool {
        if (self.enabled and self.counter > 0) {
            self.counter -= 1;
            if (self.counter == 0) {
                return true; // Channel disabled
            }
        }
        return false;
    }
};

/// Volume envelope
pub const Envelope = struct {
    volume: u4 = 0,
    direction: bool = false, // false = decrease, true = increase
    period: u3 = 0,
    timer: u8 = 0,

    pub fn trigger(self: *Envelope, initial_volume: u4, direction: bool, period: u3) void {
        self.volume = initial_volume;
        self.direction = direction;
        self.period = period;
        self.timer = period;
    }

    pub fn tick(self: *Envelope) void {
        if (self.period == 0) return;

        if (self.timer > 0) {
            self.timer -= 1;
        }

        if (self.timer == 0) {
            self.timer = self.period;
            if (self.direction and self.volume < 15) {
                self.volume += 1;
            } else if (!self.direction and self.volume > 0) {
                self.volume -= 1;
            }
        }
    }
};

/// Sweep unit (Channel 1 only)
pub const Sweep = struct {
    shadow_freq: u16 = 0,
    timer: u8 = 0,
    enabled: bool = false,
    period: u3 = 0,
    negate: bool = false,
    shift: u3 = 0,
    negate_used: bool = false,

    pub fn trigger(self: *Sweep, freq: u16, period: u3, negate: bool, shift: u3) void {
        self.shadow_freq = freq;
        self.period = period;
        self.negate = negate;
        self.shift = shift;
        self.timer = if (period == 0) 8 else period;
        self.enabled = period != 0 or shift != 0;
        self.negate_used = false;

        if (shift != 0) {
            _ = self.calculate();
        }
    }

    pub fn tick(self: *Sweep) ?u16 {
        if (self.timer > 0) {
            self.timer -= 1;
        }

        if (self.timer == 0) {
            self.timer = if (self.period == 0) 8 else self.period;

            if (self.enabled and self.period != 0) {
                const new_freq = self.calculate();
                if (new_freq) |freq| {
                    if (freq <= 2047 and self.shift != 0) {
                        self.shadow_freq = freq;
                        _ = self.calculate(); // Overflow check
                        return freq;
                    }
                }
                return null; // Overflow - disable channel
            }
        }
        return self.shadow_freq;
    }

    fn calculate(self: *Sweep) ?u16 {
        var new_freq = self.shadow_freq >> self.shift;
        if (self.negate) {
            new_freq = self.shadow_freq -% new_freq;
            self.negate_used = true;
        } else {
            new_freq = self.shadow_freq +% new_freq;
        }

        if (new_freq > 2047) {
            return null; // Overflow
        }
        return new_freq;
    }
};

/// Square wave duty cycles
const DUTY_CYCLES: [4][8]u1 = .{
    .{ 0, 0, 0, 0, 0, 0, 0, 1 }, // 12.5%
    .{ 1, 0, 0, 0, 0, 0, 0, 1 }, // 25%
    .{ 1, 0, 0, 0, 0, 1, 1, 1 }, // 50%
    .{ 0, 1, 1, 1, 1, 1, 1, 0 }, // 75%
};

/// Channel 1: Square wave with sweep
pub const Channel1 = struct {
    enabled: bool = false,
    dac_enabled: bool = false,

    duty: u2 = 0,
    duty_pos: u3 = 0,

    frequency: u16 = 0,
    freq_timer: u16 = 0,

    length: LengthCounter = LengthCounter.init(64),
    envelope: Envelope = .{},
    sweep: Sweep = .{},

    // Register values
    nr10: u8 = 0x80,
    nr11: u8 = 0xBF,
    nr12: u8 = 0xF3,
    nr13: u8 = 0xFF,
    nr14: u8 = 0xBF,

    pub fn tick(self: *Channel1) void {
        if (self.freq_timer > 0) {
            self.freq_timer -= 1;
        }

        if (self.freq_timer == 0) {
            self.freq_timer = (2048 - self.frequency) * 4;
            self.duty_pos = (self.duty_pos +% 1) & 7;
        }
    }

    pub fn tickLength(self: *Channel1) void {
        if (self.length.tick()) {
            self.enabled = false;
        }
    }

    pub fn tickEnvelope(self: *Channel1) void {
        self.envelope.tick();
    }

    pub fn tickSweep(self: *Channel1) void {
        if (self.sweep.tick()) |freq| {
            self.frequency = freq;
        } else {
            self.enabled = false;
        }
    }

    pub fn getSample(self: *const Channel1) i16 {
        if (!self.enabled or !self.dac_enabled) return 0;
        const duty_output = DUTY_CYCLES[self.duty][self.duty_pos];
        const volume: i16 = self.envelope.volume;
        return if (duty_output == 1) volume else -volume;
    }

    pub fn trigger(self: *Channel1) void {
        self.enabled = self.dac_enabled;
        if (self.length.counter == 0) {
            self.length.counter = 64;
        }
        self.freq_timer = (2048 - self.frequency) * 4;
        self.envelope.trigger(
            @truncate(self.nr12 >> 4),
            (self.nr12 & 0x08) != 0,
            @truncate(self.nr12 & 0x07),
        );
        self.sweep.trigger(
            self.frequency,
            @truncate((self.nr10 >> 4) & 0x07),
            (self.nr10 & 0x08) != 0,
            @truncate(self.nr10 & 0x07),
        );
    }
};

/// Channel 2: Square wave (no sweep)
pub const Channel2 = struct {
    enabled: bool = false,
    dac_enabled: bool = false,

    duty: u2 = 0,
    duty_pos: u3 = 0,

    frequency: u16 = 0,
    freq_timer: u16 = 0,

    length: LengthCounter = LengthCounter.init(64),
    envelope: Envelope = .{},

    nr21: u8 = 0x3F,
    nr22: u8 = 0x00,
    nr23: u8 = 0xFF,
    nr24: u8 = 0xBF,

    pub fn tick(self: *Channel2) void {
        if (self.freq_timer > 0) {
            self.freq_timer -= 1;
        }

        if (self.freq_timer == 0) {
            self.freq_timer = (2048 - self.frequency) * 4;
            self.duty_pos = (self.duty_pos +% 1) & 7;
        }
    }

    pub fn tickLength(self: *Channel2) void {
        if (self.length.tick()) {
            self.enabled = false;
        }
    }

    pub fn tickEnvelope(self: *Channel2) void {
        self.envelope.tick();
    }

    pub fn getSample(self: *const Channel2) i16 {
        if (!self.enabled or !self.dac_enabled) return 0;
        const duty_output = DUTY_CYCLES[self.duty][self.duty_pos];
        const volume: i16 = self.envelope.volume;
        return if (duty_output == 1) volume else -volume;
    }

    pub fn trigger(self: *Channel2) void {
        self.enabled = self.dac_enabled;
        if (self.length.counter == 0) {
            self.length.counter = 64;
        }
        self.freq_timer = (2048 - self.frequency) * 4;
        self.envelope.trigger(
            @truncate(self.nr22 >> 4),
            (self.nr22 & 0x08) != 0,
            @truncate(self.nr22 & 0x07),
        );
    }
};

/// Channel 3: Wave
pub const Channel3 = struct {
    enabled: bool = false,
    dac_enabled: bool = false,

    frequency: u16 = 0,
    freq_timer: u16 = 0,
    sample_pos: u5 = 0,

    volume_shift: u2 = 0,

    length: LengthCounter = LengthCounter.init(256),

    wave_ram: [16]u8 = [_]u8{0} ** 16,

    nr30: u8 = 0x7F,
    nr31: u8 = 0xFF,
    nr32: u8 = 0x9F,
    nr33: u8 = 0xFF,
    nr34: u8 = 0xBF,

    pub fn tick(self: *Channel3) void {
        if (self.freq_timer > 0) {
            self.freq_timer -= 1;
        }

        if (self.freq_timer == 0) {
            self.freq_timer = (2048 - self.frequency) * 2;
            self.sample_pos = (self.sample_pos +% 1) & 31;
        }
    }

    pub fn tickLength(self: *Channel3) void {
        if (self.length.tick()) {
            self.enabled = false;
        }
    }

    pub fn getSample(self: *const Channel3) i16 {
        if (!self.enabled or !self.dac_enabled) return 0;

        const byte_idx = self.sample_pos >> 1;
        const nibble = if (self.sample_pos & 1 == 0)
            (self.wave_ram[byte_idx] >> 4)
        else
            (self.wave_ram[byte_idx] & 0x0F);

        const shifted: i16 = switch (self.volume_shift) {
            0 => 0, // Mute
            1 => nibble, // 100%
            2 => nibble >> 1, // 50%
            3 => nibble >> 2, // 25%
        };

        return shifted - 8; // Center around 0
    }

    pub fn trigger(self: *Channel3) void {
        self.enabled = self.dac_enabled;
        if (self.length.counter == 0) {
            self.length.counter = 256;
        }
        self.freq_timer = (2048 - self.frequency) * 2;
        self.sample_pos = 0;
    }
};

/// Channel 4: Noise
pub const Channel4 = struct {
    enabled: bool = false,
    dac_enabled: bool = false,

    clock_shift: u4 = 0,
    width_mode: bool = false, // false = 15-bit, true = 7-bit
    divisor_code: u3 = 0,

    freq_timer: u32 = 0,
    lfsr: u16 = 0x7FFF,

    length: LengthCounter = LengthCounter.init(64),
    envelope: Envelope = .{},

    nr41: u8 = 0xFF,
    nr42: u8 = 0x00,
    nr43: u8 = 0x00,
    nr44: u8 = 0xBF,

    const DIVISORS: [8]u32 = .{ 8, 16, 32, 48, 64, 80, 96, 112 };

    pub fn tick(self: *Channel4) void {
        if (self.freq_timer > 0) {
            self.freq_timer -= 1;
        }

        if (self.freq_timer == 0) {
            self.freq_timer = DIVISORS[self.divisor_code] << self.clock_shift;

            const xor_result: u16 = (self.lfsr & 1) ^ ((self.lfsr >> 1) & 1);
            self.lfsr = (self.lfsr >> 1) | (xor_result << 14);

            if (self.width_mode) {
                self.lfsr &= ~@as(u16, 0x40);
                self.lfsr |= xor_result << 6;
            }
        }
    }

    pub fn tickLength(self: *Channel4) void {
        if (self.length.tick()) {
            self.enabled = false;
        }
    }

    pub fn tickEnvelope(self: *Channel4) void {
        self.envelope.tick();
    }

    pub fn getSample(self: *const Channel4) i16 {
        if (!self.enabled or !self.dac_enabled) return 0;
        const output = ~self.lfsr & 1;
        const volume: i16 = self.envelope.volume;
        return if (output == 1) volume else -volume;
    }

    pub fn trigger(self: *Channel4) void {
        self.enabled = self.dac_enabled;
        if (self.length.counter == 0) {
            self.length.counter = 64;
        }
        self.freq_timer = DIVISORS[self.divisor_code] << self.clock_shift;
        self.lfsr = 0x7FFF;
        self.envelope.trigger(
            @truncate(self.nr42 >> 4),
            (self.nr42 & 0x08) != 0,
            @truncate(self.nr42 & 0x07),
        );
    }
};
