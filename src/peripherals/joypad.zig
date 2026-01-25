//! Joypad - Input handling
//! Updates button state in IoRegisters

const IoRegisters = @import("../memory/io_registers.zig").IoRegisters;
const JoypadState = @import("../memory/io_registers.zig").JoypadState;
const Interrupt = @import("../memory/io_registers.zig").Interrupt;

pub const Button = enum {
    a,
    b,
    select,
    start,
    right,
    left,
    up,
    down,
};

pub const Joypad = struct {
    io: *IoRegisters,

    pub fn init(io: *IoRegisters) Joypad {
        return Joypad{ .io = io };
    }

    /// Set button state and request interrupt if needed
    pub fn setButton(self: *Joypad, button: Button, pressed: bool) void {
        const old_state = self.io.button_states;

        switch (button) {
            .a => self.io.button_states.a = pressed,
            .b => self.io.button_states.b = pressed,
            .select => self.io.button_states.select = pressed,
            .start => self.io.button_states.start = pressed,
            .right => self.io.button_states.right = pressed,
            .left => self.io.button_states.left = pressed,
            .up => self.io.button_states.up = pressed,
            .down => self.io.button_states.down = pressed,
        }

        // Request joypad interrupt on any button press (high to low transition)
        if (pressed and !wasPressed(old_state, button)) {
            self.io.requestInterrupt(.joypad);

            // Wake from STOP mode
            // (handled in CPU when checking joypad interrupt)
        }
    }

    /// Update all button states at once
    pub fn setState(self: *Joypad, state: JoypadState) void {
        const old = self.io.button_states;
        self.io.button_states = state;

        // Check for any new presses
        if ((state.a and !old.a) or
            (state.b and !old.b) or
            (state.select and !old.select) or
            (state.start and !old.start) or
            (state.right and !old.right) or
            (state.left and !old.left) or
            (state.up and !old.up) or
            (state.down and !old.down))
        {
            self.io.requestInterrupt(.joypad);
        }
    }
};

fn wasPressed(state: JoypadState, button: Button) bool {
    return switch (button) {
        .a => state.a,
        .b => state.b,
        .select => state.select,
        .start => state.start,
        .right => state.right,
        .left => state.left,
        .up => state.up,
        .down => state.down,
    };
}
