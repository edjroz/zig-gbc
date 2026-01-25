//! SM83 Instruction Set
//! All standard and CB-prefixed opcodes

const Cpu = @import("cpu.zig").Cpu;

/// Execute a standard opcode
pub fn execute(cpu: *Cpu, opcode: u8) void {
    switch (opcode) {
        // NOP
        0x00 => {},

        // LD BC,d16
        0x01 => cpu.regs.setBC(cpu.fetchWord()),
        // LD (BC),A
        0x02 => cpu.writeByte(cpu.regs.getBC(), cpu.regs.a),
        // INC BC
        0x03 => {
            cpu.regs.setBC(cpu.regs.getBC() +% 1);
            cpu.tick();
        },
        // INC B
        0x04 => cpu.regs.b = cpu.inc8(cpu.regs.b),
        // DEC B
        0x05 => cpu.regs.b = cpu.dec8(cpu.regs.b),
        // LD B,d8
        0x06 => cpu.regs.b = cpu.fetchByte(),
        // RLCA
        0x07 => {
            cpu.regs.a = cpu.rlc(cpu.regs.a);
            cpu.regs.f.z = false;
        },
        // LD (a16),SP
        0x08 => {
            const addr = cpu.fetchWord();
            cpu.writeWord(addr, cpu.regs.sp);
        },
        // ADD HL,BC
        0x09 => {
            cpu.regs.setHL(cpu.add16(cpu.regs.getHL(), cpu.regs.getBC()));
            cpu.tick();
        },
        // LD A,(BC)
        0x0A => cpu.regs.a = cpu.readByte(cpu.regs.getBC()),
        // DEC BC
        0x0B => {
            cpu.regs.setBC(cpu.regs.getBC() -% 1);
            cpu.tick();
        },
        // INC C
        0x0C => cpu.regs.c = cpu.inc8(cpu.regs.c),
        // DEC C
        0x0D => cpu.regs.c = cpu.dec8(cpu.regs.c),
        // LD C,d8
        0x0E => cpu.regs.c = cpu.fetchByte(),
        // RRCA
        0x0F => {
            cpu.regs.a = cpu.rrc(cpu.regs.a);
            cpu.regs.f.z = false;
        },

        // STOP
        0x10 => {
            _ = cpu.fetchByte(); // Skip next byte
            cpu.stopped = true;
        },
        // LD DE,d16
        0x11 => cpu.regs.setDE(cpu.fetchWord()),
        // LD (DE),A
        0x12 => cpu.writeByte(cpu.regs.getDE(), cpu.regs.a),
        // INC DE
        0x13 => {
            cpu.regs.setDE(cpu.regs.getDE() +% 1);
            cpu.tick();
        },
        // INC D
        0x14 => cpu.regs.d = cpu.inc8(cpu.regs.d),
        // DEC D
        0x15 => cpu.regs.d = cpu.dec8(cpu.regs.d),
        // LD D,d8
        0x16 => cpu.regs.d = cpu.fetchByte(),
        // RLA
        0x17 => {
            cpu.regs.a = cpu.rl(cpu.regs.a);
            cpu.regs.f.z = false;
        },
        // JR r8
        0x18 => jr(cpu, true),
        // ADD HL,DE
        0x19 => {
            cpu.regs.setHL(cpu.add16(cpu.regs.getHL(), cpu.regs.getDE()));
            cpu.tick();
        },
        // LD A,(DE)
        0x1A => cpu.regs.a = cpu.readByte(cpu.regs.getDE()),
        // DEC DE
        0x1B => {
            cpu.regs.setDE(cpu.regs.getDE() -% 1);
            cpu.tick();
        },
        // INC E
        0x1C => cpu.regs.e = cpu.inc8(cpu.regs.e),
        // DEC E
        0x1D => cpu.regs.e = cpu.dec8(cpu.regs.e),
        // LD E,d8
        0x1E => cpu.regs.e = cpu.fetchByte(),
        // RRA
        0x1F => {
            cpu.regs.a = cpu.rr(cpu.regs.a);
            cpu.regs.f.z = false;
        },

        // JR NZ,r8
        0x20 => jr(cpu, !cpu.regs.f.z),
        // LD HL,d16
        0x21 => cpu.regs.setHL(cpu.fetchWord()),
        // LD (HL+),A
        0x22 => cpu.writeByte(cpu.regs.getHLInc(), cpu.regs.a),
        // INC HL
        0x23 => {
            cpu.regs.setHL(cpu.regs.getHL() +% 1);
            cpu.tick();
        },
        // INC H
        0x24 => cpu.regs.h = cpu.inc8(cpu.regs.h),
        // DEC H
        0x25 => cpu.regs.h = cpu.dec8(cpu.regs.h),
        // LD H,d8
        0x26 => cpu.regs.h = cpu.fetchByte(),
        // DAA
        0x27 => cpu.daa(),
        // JR Z,r8
        0x28 => jr(cpu, cpu.regs.f.z),
        // ADD HL,HL
        0x29 => {
            cpu.regs.setHL(cpu.add16(cpu.regs.getHL(), cpu.regs.getHL()));
            cpu.tick();
        },
        // LD A,(HL+)
        0x2A => cpu.regs.a = cpu.readByte(cpu.regs.getHLInc()),
        // DEC HL
        0x2B => {
            cpu.regs.setHL(cpu.regs.getHL() -% 1);
            cpu.tick();
        },
        // INC L
        0x2C => cpu.regs.l = cpu.inc8(cpu.regs.l),
        // DEC L
        0x2D => cpu.regs.l = cpu.dec8(cpu.regs.l),
        // LD L,d8
        0x2E => cpu.regs.l = cpu.fetchByte(),
        // CPL
        0x2F => {
            cpu.regs.a = ~cpu.regs.a;
            cpu.regs.f.n = true;
            cpu.regs.f.h = true;
        },

        // JR NC,r8
        0x30 => jr(cpu, !cpu.regs.f.c),
        // LD SP,d16
        0x31 => cpu.regs.sp = cpu.fetchWord(),
        // LD (HL-),A
        0x32 => cpu.writeByte(cpu.regs.getHLDec(), cpu.regs.a),
        // INC SP
        0x33 => {
            cpu.regs.sp +%= 1;
            cpu.tick();
        },
        // INC (HL)
        0x34 => {
            const addr = cpu.regs.getHL();
            const val = cpu.readByte(addr);
            cpu.writeByte(addr, cpu.inc8(val));
        },
        // DEC (HL)
        0x35 => {
            const addr = cpu.regs.getHL();
            const val = cpu.readByte(addr);
            cpu.writeByte(addr, cpu.dec8(val));
        },
        // LD (HL),d8
        0x36 => cpu.writeByte(cpu.regs.getHL(), cpu.fetchByte()),
        // SCF
        0x37 => {
            cpu.regs.f.n = false;
            cpu.regs.f.h = false;
            cpu.regs.f.c = true;
        },
        // JR C,r8
        0x38 => jr(cpu, cpu.regs.f.c),
        // ADD HL,SP
        0x39 => {
            cpu.regs.setHL(cpu.add16(cpu.regs.getHL(), cpu.regs.sp));
            cpu.tick();
        },
        // LD A,(HL-)
        0x3A => cpu.regs.a = cpu.readByte(cpu.regs.getHLDec()),
        // DEC SP
        0x3B => {
            cpu.regs.sp -%= 1;
            cpu.tick();
        },
        // INC A
        0x3C => cpu.regs.a = cpu.inc8(cpu.regs.a),
        // DEC A
        0x3D => cpu.regs.a = cpu.dec8(cpu.regs.a),
        // LD A,d8
        0x3E => cpu.regs.a = cpu.fetchByte(),
        // CCF
        0x3F => {
            cpu.regs.f.n = false;
            cpu.regs.f.h = false;
            cpu.regs.f.c = !cpu.regs.f.c;
        },

        // LD B,r
        0x40 => cpu.regs.b = cpu.regs.b,
        0x41 => cpu.regs.b = cpu.regs.c,
        0x42 => cpu.regs.b = cpu.regs.d,
        0x43 => cpu.regs.b = cpu.regs.e,
        0x44 => cpu.regs.b = cpu.regs.h,
        0x45 => cpu.regs.b = cpu.regs.l,
        0x46 => cpu.regs.b = cpu.readByte(cpu.regs.getHL()),
        0x47 => cpu.regs.b = cpu.regs.a,

        // LD C,r
        0x48 => cpu.regs.c = cpu.regs.b,
        0x49 => cpu.regs.c = cpu.regs.c,
        0x4A => cpu.regs.c = cpu.regs.d,
        0x4B => cpu.regs.c = cpu.regs.e,
        0x4C => cpu.regs.c = cpu.regs.h,
        0x4D => cpu.regs.c = cpu.regs.l,
        0x4E => cpu.regs.c = cpu.readByte(cpu.regs.getHL()),
        0x4F => cpu.regs.c = cpu.regs.a,

        // LD D,r
        0x50 => cpu.regs.d = cpu.regs.b,
        0x51 => cpu.regs.d = cpu.regs.c,
        0x52 => cpu.regs.d = cpu.regs.d,
        0x53 => cpu.regs.d = cpu.regs.e,
        0x54 => cpu.regs.d = cpu.regs.h,
        0x55 => cpu.regs.d = cpu.regs.l,
        0x56 => cpu.regs.d = cpu.readByte(cpu.regs.getHL()),
        0x57 => cpu.regs.d = cpu.regs.a,

        // LD E,r
        0x58 => cpu.regs.e = cpu.regs.b,
        0x59 => cpu.regs.e = cpu.regs.c,
        0x5A => cpu.regs.e = cpu.regs.d,
        0x5B => cpu.regs.e = cpu.regs.e,
        0x5C => cpu.regs.e = cpu.regs.h,
        0x5D => cpu.regs.e = cpu.regs.l,
        0x5E => cpu.regs.e = cpu.readByte(cpu.regs.getHL()),
        0x5F => cpu.regs.e = cpu.regs.a,

        // LD H,r
        0x60 => cpu.regs.h = cpu.regs.b,
        0x61 => cpu.regs.h = cpu.regs.c,
        0x62 => cpu.regs.h = cpu.regs.d,
        0x63 => cpu.regs.h = cpu.regs.e,
        0x64 => cpu.regs.h = cpu.regs.h,
        0x65 => cpu.regs.h = cpu.regs.l,
        0x66 => cpu.regs.h = cpu.readByte(cpu.regs.getHL()),
        0x67 => cpu.regs.h = cpu.regs.a,

        // LD L,r
        0x68 => cpu.regs.l = cpu.regs.b,
        0x69 => cpu.regs.l = cpu.regs.c,
        0x6A => cpu.regs.l = cpu.regs.d,
        0x6B => cpu.regs.l = cpu.regs.e,
        0x6C => cpu.regs.l = cpu.regs.h,
        0x6D => cpu.regs.l = cpu.regs.l,
        0x6E => cpu.regs.l = cpu.readByte(cpu.regs.getHL()),
        0x6F => cpu.regs.l = cpu.regs.a,

        // LD (HL),r
        0x70 => cpu.writeByte(cpu.regs.getHL(), cpu.regs.b),
        0x71 => cpu.writeByte(cpu.regs.getHL(), cpu.regs.c),
        0x72 => cpu.writeByte(cpu.regs.getHL(), cpu.regs.d),
        0x73 => cpu.writeByte(cpu.regs.getHL(), cpu.regs.e),
        0x74 => cpu.writeByte(cpu.regs.getHL(), cpu.regs.h),
        0x75 => cpu.writeByte(cpu.regs.getHL(), cpu.regs.l),
        // HALT
        0x76 => {
            if (!cpu.io.ime and cpu.io.hasInterrupt()) {
                // HALT bug
                cpu.halt_bug = true;
            } else {
                cpu.halted = true;
            }
        },
        0x77 => cpu.writeByte(cpu.regs.getHL(), cpu.regs.a),

        // LD A,r
        0x78 => cpu.regs.a = cpu.regs.b,
        0x79 => cpu.regs.a = cpu.regs.c,
        0x7A => cpu.regs.a = cpu.regs.d,
        0x7B => cpu.regs.a = cpu.regs.e,
        0x7C => cpu.regs.a = cpu.regs.h,
        0x7D => cpu.regs.a = cpu.regs.l,
        0x7E => cpu.regs.a = cpu.readByte(cpu.regs.getHL()),
        0x7F => cpu.regs.a = cpu.regs.a,

        // ADD A,r
        0x80 => cpu.regs.a = cpu.add8(cpu.regs.a, cpu.regs.b, false),
        0x81 => cpu.regs.a = cpu.add8(cpu.regs.a, cpu.regs.c, false),
        0x82 => cpu.regs.a = cpu.add8(cpu.regs.a, cpu.regs.d, false),
        0x83 => cpu.regs.a = cpu.add8(cpu.regs.a, cpu.regs.e, false),
        0x84 => cpu.regs.a = cpu.add8(cpu.regs.a, cpu.regs.h, false),
        0x85 => cpu.regs.a = cpu.add8(cpu.regs.a, cpu.regs.l, false),
        0x86 => cpu.regs.a = cpu.add8(cpu.regs.a, cpu.readByte(cpu.regs.getHL()), false),
        0x87 => cpu.regs.a = cpu.add8(cpu.regs.a, cpu.regs.a, false),

        // ADC A,r
        0x88 => cpu.regs.a = cpu.add8(cpu.regs.a, cpu.regs.b, true),
        0x89 => cpu.regs.a = cpu.add8(cpu.regs.a, cpu.regs.c, true),
        0x8A => cpu.regs.a = cpu.add8(cpu.regs.a, cpu.regs.d, true),
        0x8B => cpu.regs.a = cpu.add8(cpu.regs.a, cpu.regs.e, true),
        0x8C => cpu.regs.a = cpu.add8(cpu.regs.a, cpu.regs.h, true),
        0x8D => cpu.regs.a = cpu.add8(cpu.regs.a, cpu.regs.l, true),
        0x8E => cpu.regs.a = cpu.add8(cpu.regs.a, cpu.readByte(cpu.regs.getHL()), true),
        0x8F => cpu.regs.a = cpu.add8(cpu.regs.a, cpu.regs.a, true),

        // SUB r
        0x90 => cpu.regs.a = cpu.sub8(cpu.regs.a, cpu.regs.b, false),
        0x91 => cpu.regs.a = cpu.sub8(cpu.regs.a, cpu.regs.c, false),
        0x92 => cpu.regs.a = cpu.sub8(cpu.regs.a, cpu.regs.d, false),
        0x93 => cpu.regs.a = cpu.sub8(cpu.regs.a, cpu.regs.e, false),
        0x94 => cpu.regs.a = cpu.sub8(cpu.regs.a, cpu.regs.h, false),
        0x95 => cpu.regs.a = cpu.sub8(cpu.regs.a, cpu.regs.l, false),
        0x96 => cpu.regs.a = cpu.sub8(cpu.regs.a, cpu.readByte(cpu.regs.getHL()), false),
        0x97 => cpu.regs.a = cpu.sub8(cpu.regs.a, cpu.regs.a, false),

        // SBC A,r
        0x98 => cpu.regs.a = cpu.sub8(cpu.regs.a, cpu.regs.b, true),
        0x99 => cpu.regs.a = cpu.sub8(cpu.regs.a, cpu.regs.c, true),
        0x9A => cpu.regs.a = cpu.sub8(cpu.regs.a, cpu.regs.d, true),
        0x9B => cpu.regs.a = cpu.sub8(cpu.regs.a, cpu.regs.e, true),
        0x9C => cpu.regs.a = cpu.sub8(cpu.regs.a, cpu.regs.h, true),
        0x9D => cpu.regs.a = cpu.sub8(cpu.regs.a, cpu.regs.l, true),
        0x9E => cpu.regs.a = cpu.sub8(cpu.regs.a, cpu.readByte(cpu.regs.getHL()), true),
        0x9F => cpu.regs.a = cpu.sub8(cpu.regs.a, cpu.regs.a, true),

        // AND r
        0xA0 => cpu.regs.a = cpu.and8(cpu.regs.a, cpu.regs.b),
        0xA1 => cpu.regs.a = cpu.and8(cpu.regs.a, cpu.regs.c),
        0xA2 => cpu.regs.a = cpu.and8(cpu.regs.a, cpu.regs.d),
        0xA3 => cpu.regs.a = cpu.and8(cpu.regs.a, cpu.regs.e),
        0xA4 => cpu.regs.a = cpu.and8(cpu.regs.a, cpu.regs.h),
        0xA5 => cpu.regs.a = cpu.and8(cpu.regs.a, cpu.regs.l),
        0xA6 => cpu.regs.a = cpu.and8(cpu.regs.a, cpu.readByte(cpu.regs.getHL())),
        0xA7 => cpu.regs.a = cpu.and8(cpu.regs.a, cpu.regs.a),

        // XOR r
        0xA8 => cpu.regs.a = cpu.xor8(cpu.regs.a, cpu.regs.b),
        0xA9 => cpu.regs.a = cpu.xor8(cpu.regs.a, cpu.regs.c),
        0xAA => cpu.regs.a = cpu.xor8(cpu.regs.a, cpu.regs.d),
        0xAB => cpu.regs.a = cpu.xor8(cpu.regs.a, cpu.regs.e),
        0xAC => cpu.regs.a = cpu.xor8(cpu.regs.a, cpu.regs.h),
        0xAD => cpu.regs.a = cpu.xor8(cpu.regs.a, cpu.regs.l),
        0xAE => cpu.regs.a = cpu.xor8(cpu.regs.a, cpu.readByte(cpu.regs.getHL())),
        0xAF => cpu.regs.a = cpu.xor8(cpu.regs.a, cpu.regs.a),

        // OR r
        0xB0 => cpu.regs.a = cpu.or8(cpu.regs.a, cpu.regs.b),
        0xB1 => cpu.regs.a = cpu.or8(cpu.regs.a, cpu.regs.c),
        0xB2 => cpu.regs.a = cpu.or8(cpu.regs.a, cpu.regs.d),
        0xB3 => cpu.regs.a = cpu.or8(cpu.regs.a, cpu.regs.e),
        0xB4 => cpu.regs.a = cpu.or8(cpu.regs.a, cpu.regs.h),
        0xB5 => cpu.regs.a = cpu.or8(cpu.regs.a, cpu.regs.l),
        0xB6 => cpu.regs.a = cpu.or8(cpu.regs.a, cpu.readByte(cpu.regs.getHL())),
        0xB7 => cpu.regs.a = cpu.or8(cpu.regs.a, cpu.regs.a),

        // CP r
        0xB8 => cpu.cp8(cpu.regs.a, cpu.regs.b),
        0xB9 => cpu.cp8(cpu.regs.a, cpu.regs.c),
        0xBA => cpu.cp8(cpu.regs.a, cpu.regs.d),
        0xBB => cpu.cp8(cpu.regs.a, cpu.regs.e),
        0xBC => cpu.cp8(cpu.regs.a, cpu.regs.h),
        0xBD => cpu.cp8(cpu.regs.a, cpu.regs.l),
        0xBE => cpu.cp8(cpu.regs.a, cpu.readByte(cpu.regs.getHL())),
        0xBF => cpu.cp8(cpu.regs.a, cpu.regs.a),

        // RET NZ
        0xC0 => ret(cpu, !cpu.regs.f.z),
        // POP BC
        0xC1 => cpu.regs.setBC(cpu.popWord()),
        // JP NZ,a16
        0xC2 => jp(cpu, !cpu.regs.f.z),
        // JP a16
        0xC3 => {
            cpu.regs.pc = cpu.fetchWord();
            cpu.tick();
        },
        // CALL NZ,a16
        0xC4 => call(cpu, !cpu.regs.f.z),
        // PUSH BC
        0xC5 => {
            cpu.tick();
            cpu.pushWord(cpu.regs.getBC());
        },
        // ADD A,d8
        0xC6 => cpu.regs.a = cpu.add8(cpu.regs.a, cpu.fetchByte(), false),
        // RST 00H
        0xC7 => rst(cpu, 0x00),
        // RET Z
        0xC8 => ret(cpu, cpu.regs.f.z),
        // RET
        0xC9 => {
            cpu.regs.pc = cpu.popWord();
            cpu.tick();
        },
        // JP Z,a16
        0xCA => jp(cpu, cpu.regs.f.z),
        // PREFIX CB (handled in cpu.zig)
        0xCB => {},
        // CALL Z,a16
        0xCC => call(cpu, cpu.regs.f.z),
        // CALL a16
        0xCD => {
            const addr = cpu.fetchWord();
            cpu.tick();
            cpu.pushWord(cpu.regs.pc);
            cpu.regs.pc = addr;
        },
        // ADC A,d8
        0xCE => cpu.regs.a = cpu.add8(cpu.regs.a, cpu.fetchByte(), true),
        // RST 08H
        0xCF => rst(cpu, 0x08),

        // RET NC
        0xD0 => ret(cpu, !cpu.regs.f.c),
        // POP DE
        0xD1 => cpu.regs.setDE(cpu.popWord()),
        // JP NC,a16
        0xD2 => jp(cpu, !cpu.regs.f.c),
        // Invalid
        0xD3 => {},
        // CALL NC,a16
        0xD4 => call(cpu, !cpu.regs.f.c),
        // PUSH DE
        0xD5 => {
            cpu.tick();
            cpu.pushWord(cpu.regs.getDE());
        },
        // SUB d8
        0xD6 => cpu.regs.a = cpu.sub8(cpu.regs.a, cpu.fetchByte(), false),
        // RST 10H
        0xD7 => rst(cpu, 0x10),
        // RET C
        0xD8 => ret(cpu, cpu.regs.f.c),
        // RETI
        0xD9 => {
            cpu.regs.pc = cpu.popWord();
            cpu.tick();
            cpu.io.ime = true;
        },
        // JP C,a16
        0xDA => jp(cpu, cpu.regs.f.c),
        // Invalid
        0xDB => {},
        // CALL C,a16
        0xDC => call(cpu, cpu.regs.f.c),
        // Invalid
        0xDD => {},
        // SBC A,d8
        0xDE => cpu.regs.a = cpu.sub8(cpu.regs.a, cpu.fetchByte(), true),
        // RST 18H
        0xDF => rst(cpu, 0x18),

        // LDH (a8),A
        0xE0 => cpu.writeByte(0xFF00 | @as(u16, cpu.fetchByte()), cpu.regs.a),
        // POP HL
        0xE1 => cpu.regs.setHL(cpu.popWord()),
        // LD (C),A
        0xE2 => cpu.writeByte(0xFF00 | @as(u16, cpu.regs.c), cpu.regs.a),
        // Invalid
        0xE3 => {},
        // Invalid
        0xE4 => {},
        // PUSH HL
        0xE5 => {
            cpu.tick();
            cpu.pushWord(cpu.regs.getHL());
        },
        // AND d8
        0xE6 => cpu.regs.a = cpu.and8(cpu.regs.a, cpu.fetchByte()),
        // RST 20H
        0xE7 => rst(cpu, 0x20),
        // ADD SP,r8
        0xE8 => {
            const offset: i8 = @bitCast(cpu.fetchByte());
            cpu.regs.sp = cpu.addSp(offset);
            cpu.tick();
            cpu.tick();
        },
        // JP (HL)
        0xE9 => cpu.regs.pc = cpu.regs.getHL(),
        // LD (a16),A
        0xEA => cpu.writeByte(cpu.fetchWord(), cpu.regs.a),
        // Invalid
        0xEB => {},
        // Invalid
        0xEC => {},
        // Invalid
        0xED => {},
        // XOR d8
        0xEE => cpu.regs.a = cpu.xor8(cpu.regs.a, cpu.fetchByte()),
        // RST 28H
        0xEF => rst(cpu, 0x28),

        // LDH A,(a8)
        0xF0 => cpu.regs.a = cpu.readByte(0xFF00 | @as(u16, cpu.fetchByte())),
        // POP AF
        0xF1 => cpu.regs.setAF(cpu.popWord()),
        // LD A,(C)
        0xF2 => cpu.regs.a = cpu.readByte(0xFF00 | @as(u16, cpu.regs.c)),
        // DI
        0xF3 => {
            cpu.io.ime = false;
            cpu.io.ime_scheduled = false;
        },
        // Invalid
        0xF4 => {},
        // PUSH AF
        0xF5 => {
            cpu.tick();
            cpu.pushWord(cpu.regs.getAF());
        },
        // OR d8
        0xF6 => cpu.regs.a = cpu.or8(cpu.regs.a, cpu.fetchByte()),
        // RST 30H
        0xF7 => rst(cpu, 0x30),
        // LD HL,SP+r8
        0xF8 => {
            const offset: i8 = @bitCast(cpu.fetchByte());
            cpu.regs.setHL(cpu.addSp(offset));
            cpu.tick();
        },
        // LD SP,HL
        0xF9 => {
            cpu.regs.sp = cpu.regs.getHL();
            cpu.tick();
        },
        // LD A,(a16)
        0xFA => cpu.regs.a = cpu.readByte(cpu.fetchWord()),
        // EI
        0xFB => cpu.io.ime_scheduled = true,
        // Invalid
        0xFC => {},
        // Invalid
        0xFD => {},
        // CP d8
        0xFE => cpu.cp8(cpu.regs.a, cpu.fetchByte()),
        // RST 38H
        0xFF => rst(cpu, 0x38),
    }
}

/// Execute a CB-prefixed opcode
pub fn executeCb(cpu: *Cpu, opcode: u8) void {
    const reg_idx: u3 = @truncate(opcode & 0x07);
    const bit_idx: u3 = @truncate((opcode >> 3) & 0x07);
    const op_type: u2 = @truncate((opcode >> 6) & 0x03);

    // Get operand
    var val: u8 = switch (reg_idx) {
        0 => cpu.regs.b,
        1 => cpu.regs.c,
        2 => cpu.regs.d,
        3 => cpu.regs.e,
        4 => cpu.regs.h,
        5 => cpu.regs.l,
        6 => cpu.readByte(cpu.regs.getHL()),
        7 => cpu.regs.a,
    };

    // Execute operation
    switch (op_type) {
        0 => {
            // Rotate/shift operations
            const shift_op: u3 = @truncate((opcode >> 3) & 0x07);
            val = switch (shift_op) {
                0 => cpu.rlc(val),
                1 => cpu.rrc(val),
                2 => cpu.rl(val),
                3 => cpu.rr(val),
                4 => cpu.sla(val),
                5 => cpu.sra(val),
                6 => cpu.swap(val),
                7 => cpu.srl(val),
            };
        },
        1 => {
            // BIT b,r
            cpu.bit(bit_idx, val);
            return; // Don't write back
        },
        2 => {
            // RES b,r
            val &= ~(@as(u8, 1) << bit_idx);
        },
        3 => {
            // SET b,r
            val |= @as(u8, 1) << bit_idx;
        },
    }

    // Write back result
    switch (reg_idx) {
        0 => cpu.regs.b = val,
        1 => cpu.regs.c = val,
        2 => cpu.regs.d = val,
        3 => cpu.regs.e = val,
        4 => cpu.regs.h = val,
        5 => cpu.regs.l = val,
        6 => cpu.writeByte(cpu.regs.getHL(), val),
        7 => cpu.regs.a = val,
    }
}

// Helper functions

fn jr(cpu: *Cpu, cond: bool) void {
    const offset: i8 = @bitCast(cpu.fetchByte());
    if (cond) {
        const offset_u16: u16 = @bitCast(@as(i16, offset));
        cpu.regs.pc = cpu.regs.pc +% offset_u16;
        cpu.tick();
    }
}

fn jp(cpu: *Cpu, cond: bool) void {
    const addr = cpu.fetchWord();
    if (cond) {
        cpu.regs.pc = addr;
        cpu.tick();
    }
}

fn ret(cpu: *Cpu, cond: bool) void {
    cpu.tick();
    if (cond) {
        cpu.regs.pc = cpu.popWord();
        cpu.tick();
    }
}

fn call(cpu: *Cpu, cond: bool) void {
    const addr = cpu.fetchWord();
    if (cond) {
        cpu.tick();
        cpu.pushWord(cpu.regs.pc);
        cpu.regs.pc = addr;
    }
}

fn rst(cpu: *Cpu, addr: u16) void {
    cpu.tick();
    cpu.pushWord(cpu.regs.pc);
    cpu.regs.pc = addr;
}
