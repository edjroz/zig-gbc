//! SM83 CPU
//! The main CPU core with fetch-decode-execute and interrupt handling.

const std = @import("std");
const Registers = @import("registers.zig").Registers;
const IoRegisters = @import("../memory/io_registers.zig").IoRegisters;
const Interrupt = @import("../memory/io_registers.zig").Interrupt;
const Mmu = @import("../memory/mmu.zig").Mmu;
const opcodes = @import("opcodes.zig");

pub const Cpu = struct {
    regs: Registers = .{},
    io: *IoRegisters,
    mmu: *Mmu,

    halted: bool = false,
    halt_bug: bool = false,
    stopped: bool = false,

    /// Cycles accumulated this step (in T-cycles, 4 T-cycles = 1 M-cycle)
    cycles: u32 = 0,

    /// Double speed mode (GBC)
    double_speed: bool = false,

    pub fn init(io: *IoRegisters, mmu: *Mmu) Cpu {
        return Cpu{
            .io = io,
            .mmu = mmu,
        };
    }

    /// Initialize for DMG or GBC mode
    pub fn reset(self: *Cpu, gbc_mode: bool) void {
        if (gbc_mode) {
            self.regs.initGbc();
        } else {
            self.regs.initDmg();
        }
        self.halted = false;
        self.halt_bug = false;
        self.stopped = false;
        self.cycles = 0;
        self.double_speed = false;
    }

    /// Execute one instruction, return T-cycles used
    pub fn step(self: *Cpu) u32 {
        self.cycles = 0;

        // Handle pending EI
        if (self.io.ime_scheduled) {
            self.io.ime_scheduled = false;
            self.io.ime = true;
        }

        // Check interrupts
        if (self.handleInterrupts()) {
            return self.cycles;
        }

        // Halted - just tick
        if (self.halted) {
            self.tick();
            return self.cycles;
        }

        // Stopped - wait for button press
        if (self.stopped) {
            self.tick();
            // Check for speed switch (GBC)
            if (self.io.gbc_mode and self.io.key1.prepare_switch) {
                self.io.key1.prepare_switch = false;
                self.io.key1.current_speed = !self.io.key1.current_speed;
                self.double_speed = self.io.key1.current_speed;
                self.stopped = false;
            }
            return self.cycles;
        }

        // Fetch opcode
        var opcode = self.fetchByte();

        // HALT bug: PC doesn't increment for next read
        if (self.halt_bug) {
            self.halt_bug = false;
            self.regs.pc -%= 1;
        }

        // Execute
        if (opcode == 0xCB) {
            opcode = self.fetchByte();
            opcodes.executeCb(self, opcode);
        } else {
            opcodes.execute(self, opcode);
        }

        return self.cycles;
    }

    /// Handle interrupts, returns true if an interrupt was serviced
    fn handleInterrupts(self: *Cpu) bool {
        const pending = self.io.getPendingInterrupts();

        if (pending != 0) {
            // Exit halt even if IME is disabled
            self.halted = false;
        }

        if (!self.io.ime) return false;
        if (pending == 0) return false;

        // Service highest priority interrupt
        const int = self.io.getHighestInterrupt() orelse return false;

        // Disable IME
        self.io.ime = false;

        // Clear interrupt flag
        self.io.interrupt_flag.clear(int);

        // Push PC
        self.tick();
        self.tick();
        self.pushWord(self.regs.pc);

        // Jump to handler
        self.regs.pc = switch (int) {
            .vblank => 0x0040,
            .lcd_stat => 0x0048,
            .timer => 0x0050,
            .serial => 0x0058,
            .joypad => 0x0060,
        };

        self.tick();
        return true;
    }

    // Memory access with cycle counting

    pub fn fetchByte(self: *Cpu) u8 {
        const val = self.readByte(self.regs.pc);
        self.regs.pc +%= 1;
        return val;
    }

    pub fn fetchWord(self: *Cpu) u16 {
        const lo: u16 = self.fetchByte();
        const hi: u16 = self.fetchByte();
        return (hi << 8) | lo;
    }

    pub fn readByte(self: *Cpu, addr: u16) u8 {
        self.tick();
        return self.mmu.read(addr);
    }

    pub fn writeByte(self: *Cpu, addr: u16, val: u8) void {
        self.tick();
        self.mmu.write(addr, val);
    }

    pub fn readWord(self: *Cpu, addr: u16) u16 {
        const lo: u16 = self.readByte(addr);
        const hi: u16 = self.readByte(addr +% 1);
        return (hi << 8) | lo;
    }

    pub fn writeWord(self: *Cpu, addr: u16, val: u16) void {
        self.writeByte(addr, @truncate(val));
        self.writeByte(addr +% 1, @truncate(val >> 8));
    }

    pub fn pushByte(self: *Cpu, val: u8) void {
        self.regs.sp -%= 1;
        self.writeByte(self.regs.sp, val);
    }

    pub fn popByte(self: *Cpu) u8 {
        const val = self.readByte(self.regs.sp);
        self.regs.sp +%= 1;
        return val;
    }

    pub fn pushWord(self: *Cpu, val: u16) void {
        self.pushByte(@truncate(val >> 8));
        self.pushByte(@truncate(val));
    }

    pub fn popWord(self: *Cpu) u16 {
        const lo: u16 = self.popByte();
        const hi: u16 = self.popByte();
        return (hi << 8) | lo;
    }

    /// Tick 1 M-cycle (4 T-cycles)
    pub fn tick(self: *Cpu) void {
        self.cycles += 4;
    }

    // ALU operations

    pub fn add8(self: *Cpu, a: u8, b: u8, use_carry: bool) u8 {
        const carry: u8 = if (use_carry and self.regs.f.c) 1 else 0;
        const result = @as(u16, a) + b + carry;
        const result8: u8 = @truncate(result);

        self.regs.f.z = result8 == 0;
        self.regs.f.n = false;
        self.regs.f.h = (a & 0x0F) + (b & 0x0F) + carry > 0x0F;
        self.regs.f.c = result > 0xFF;

        return result8;
    }

    pub fn sub8(self: *Cpu, a: u8, b: u8, use_carry: bool) u8 {
        const carry: u8 = if (use_carry and self.regs.f.c) 1 else 0;
        const result = @as(i16, a) - b - carry;
        const result8: u8 = @truncate(@as(u16, @bitCast(result)));

        self.regs.f.z = result8 == 0;
        self.regs.f.n = true;
        self.regs.f.h = (@as(i16, a & 0x0F) - (b & 0x0F) - carry) < 0;
        self.regs.f.c = result < 0;

        return result8;
    }

    pub fn and8(self: *Cpu, a: u8, b: u8) u8 {
        const result = a & b;
        self.regs.f.z = result == 0;
        self.regs.f.n = false;
        self.regs.f.h = true;
        self.regs.f.c = false;
        return result;
    }

    pub fn or8(self: *Cpu, a: u8, b: u8) u8 {
        const result = a | b;
        self.regs.f.z = result == 0;
        self.regs.f.n = false;
        self.regs.f.h = false;
        self.regs.f.c = false;
        return result;
    }

    pub fn xor8(self: *Cpu, a: u8, b: u8) u8 {
        const result = a ^ b;
        self.regs.f.z = result == 0;
        self.regs.f.n = false;
        self.regs.f.h = false;
        self.regs.f.c = false;
        return result;
    }

    pub fn cp8(self: *Cpu, a: u8, b: u8) void {
        _ = self.sub8(a, b, false);
    }

    pub fn inc8(self: *Cpu, val: u8) u8 {
        const result = val +% 1;
        self.regs.f.z = result == 0;
        self.regs.f.n = false;
        self.regs.f.h = (val & 0x0F) == 0x0F;
        return result;
    }

    pub fn dec8(self: *Cpu, val: u8) u8 {
        const result = val -% 1;
        self.regs.f.z = result == 0;
        self.regs.f.n = true;
        self.regs.f.h = (val & 0x0F) == 0x00;
        return result;
    }

    pub fn add16(self: *Cpu, a: u16, b: u16) u16 {
        const result = @as(u32, a) + b;
        self.regs.f.n = false;
        self.regs.f.h = (a & 0x0FFF) + (b & 0x0FFF) > 0x0FFF;
        self.regs.f.c = result > 0xFFFF;
        return @truncate(result);
    }

    pub fn addSp(self: *Cpu, offset: i8) u16 {
        const sp = self.regs.sp;
        const offset_u16: u16 = @bitCast(@as(i16, offset));
        const result = sp +% offset_u16;

        self.regs.f.z = false;
        self.regs.f.n = false;
        self.regs.f.h = ((sp & 0x0F) + (@as(u16, @bitCast(@as(i16, offset))) & 0x0F)) > 0x0F;
        self.regs.f.c = ((sp & 0xFF) + (@as(u16, @bitCast(@as(i16, offset))) & 0xFF)) > 0xFF;

        return result;
    }

    // Rotate/shift operations

    pub fn rlc(self: *Cpu, val: u8) u8 {
        const carry = (val >> 7) & 1;
        const result = (val << 1) | carry;
        self.regs.f.z = result == 0;
        self.regs.f.n = false;
        self.regs.f.h = false;
        self.regs.f.c = carry != 0;
        return result;
    }

    pub fn rrc(self: *Cpu, val: u8) u8 {
        const carry = val & 1;
        const result = (val >> 1) | (carry << 7);
        self.regs.f.z = result == 0;
        self.regs.f.n = false;
        self.regs.f.h = false;
        self.regs.f.c = carry != 0;
        return result;
    }

    pub fn rl(self: *Cpu, val: u8) u8 {
        const old_carry: u8 = if (self.regs.f.c) 1 else 0;
        const new_carry = (val >> 7) & 1;
        const result = (val << 1) | old_carry;
        self.regs.f.z = result == 0;
        self.regs.f.n = false;
        self.regs.f.h = false;
        self.regs.f.c = new_carry != 0;
        return result;
    }

    pub fn rr(self: *Cpu, val: u8) u8 {
        const old_carry: u8 = if (self.regs.f.c) 0x80 else 0;
        const new_carry = val & 1;
        const result = (val >> 1) | old_carry;
        self.regs.f.z = result == 0;
        self.regs.f.n = false;
        self.regs.f.h = false;
        self.regs.f.c = new_carry != 0;
        return result;
    }

    pub fn sla(self: *Cpu, val: u8) u8 {
        const carry = (val >> 7) & 1;
        const result = val << 1;
        self.regs.f.z = result == 0;
        self.regs.f.n = false;
        self.regs.f.h = false;
        self.regs.f.c = carry != 0;
        return result;
    }

    pub fn sra(self: *Cpu, val: u8) u8 {
        const carry = val & 1;
        const result = (@as(i8, @bitCast(val)) >> 1);
        const result_u8: u8 = @bitCast(result);
        self.regs.f.z = result_u8 == 0;
        self.regs.f.n = false;
        self.regs.f.h = false;
        self.regs.f.c = carry != 0;
        return result_u8;
    }

    pub fn srl(self: *Cpu, val: u8) u8 {
        const carry = val & 1;
        const result = val >> 1;
        self.regs.f.z = result == 0;
        self.regs.f.n = false;
        self.regs.f.h = false;
        self.regs.f.c = carry != 0;
        return result;
    }

    pub fn swap(self: *Cpu, val: u8) u8 {
        const result = (val >> 4) | (val << 4);
        self.regs.f.z = result == 0;
        self.regs.f.n = false;
        self.regs.f.h = false;
        self.regs.f.c = false;
        return result;
    }

    pub fn bit(self: *Cpu, b: u3, val: u8) void {
        self.regs.f.z = (val & (@as(u8, 1) << b)) == 0;
        self.regs.f.n = false;
        self.regs.f.h = true;
    }

    pub fn daa(self: *Cpu) void {
        var a = self.regs.a;
        var adjust: u8 = 0;

        if (self.regs.f.n) {
            if (self.regs.f.c) adjust += 0x60;
            if (self.regs.f.h) adjust += 0x06;
            a -%= adjust;
        } else {
            if (self.regs.f.c or a > 0x99) {
                adjust += 0x60;
                self.regs.f.c = true;
            }
            if (self.regs.f.h or (a & 0x0F) > 0x09) {
                adjust += 0x06;
            }
            a +%= adjust;
        }

        self.regs.a = a;
        self.regs.f.z = a == 0;
        self.regs.f.h = false;
    }
};
