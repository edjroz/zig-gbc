//! Timer - DIV/TIMA with falling edge detection
//! Accurate implementation of timer obscura including TAC glitch

const IoRegisters = @import("../memory/io_registers.zig").IoRegisters;
const Interrupt = @import("../memory/io_registers.zig").Interrupt;

pub const Timer = struct {
    io: *IoRegisters,

    pub fn init(io: *IoRegisters) Timer {
        return Timer{ .io = io };
    }

    /// Tick timer by given number of T-cycles
    pub fn tick(self: *Timer, cycles: u32) void {
        var i: u32 = 0;
        while (i < cycles) : (i += 1) {
            self.tickOnce();
        }
    }

    /// Tick timer by one T-cycle
    fn tickOnce(self: *Timer) void {
        // Handle TIMA overflow from previous cycle
        if (self.io.tima_overflow_cycle) {
            self.io.tima_overflow_cycle = false;
            self.io.tima = self.io.tma;
            self.io.requestInterrupt(.timer);
            self.io.tima_reload_scheduled = false;
        }

        if (self.io.tima_reload_scheduled) {
            self.io.tima_overflow_cycle = true;
            self.io.tima_reload_scheduled = false;
        }

        // Get the bit position for falling edge detection
        const bit_pos = self.io.tac.getDivBit();
        const old_bit = (self.io.div_counter >> bit_pos) & 1;

        // Increment DIV counter
        self.io.div_counter +%= 1;

        // Check for falling edge when timer is enabled
        if (self.io.tac.enable) {
            const new_bit = (self.io.div_counter >> bit_pos) & 1;
            if (old_bit == 1 and new_bit == 0) {
                // Falling edge - increment TIMA
                const result = @addWithOverflow(self.io.tima, 1);
                self.io.tima = result[0];
                if (result[1] != 0) {
                    // Overflow - schedule reload for next cycle
                    self.io.tima_reload_scheduled = true;
                }
            }
        }
    }
};
