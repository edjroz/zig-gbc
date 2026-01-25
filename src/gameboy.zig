//! GameBoy - Top-level Orchestrator
//! Factory function creates a fully-initialized GameBoy with all components wired.

const std = @import("std");
const Allocator = std.mem.Allocator;

const IoRegisters = @import("memory/io_registers.zig").IoRegisters;
const Mmu = @import("memory/mmu.zig").Mmu;
const Cartridge = @import("memory/cartridge.zig").Cartridge;
const Cpu = @import("core/cpu.zig").Cpu;
const Ppu = @import("graphics/ppu.zig").Ppu;
const Apu = @import("audio/apu.zig").Apu;
const Timer = @import("peripherals/timer.zig").Timer;
const Joypad = @import("peripherals/joypad.zig").Joypad;
pub const Button = @import("peripherals/joypad.zig").Button;

const CYCLES_PER_FRAME: u32 = 70224; // 154 scanlines * 456 dots

pub const GameBoy = struct {
    allocator: Allocator,

    // Core components (owned)
    io: IoRegisters,
    cartridge: *Cartridge,
    mmu: Mmu,
    cpu: Cpu,
    ppu: Ppu,
    apu: Apu,
    timer: Timer,
    joypad: Joypad,

    // Cycle tracking
    frame_cycles: u32 = 0,

    /// Create a fully-initialized GameBoy
    pub fn create(allocator: Allocator, rom_data: []const u8) !*GameBoy {
        // Load cartridge first
        const cartridge = try Cartridge.load(allocator, rom_data);
        errdefer cartridge.deinit();

        // Allocate GameBoy struct
        var gb = try allocator.create(GameBoy);
        errdefer allocator.destroy(gb);

        // Initialize I/O registers
        gb.allocator = allocator;
        gb.io = IoRegisters{};
        gb.cartridge = cartridge;

        // Detect GBC mode
        gb.io.gbc_mode = cartridge.isGbc();

        // Initialize MMU with references
        gb.mmu = Mmu.init(&gb.io, gb.cartridge);

        // Initialize CPU with references
        gb.cpu = Cpu.init(&gb.io, &gb.mmu);
        gb.cpu.reset(gb.io.gbc_mode);

        // Initialize PPU with references
        gb.ppu = Ppu.init(&gb.io, &gb.mmu);

        // Initialize APU with reference
        gb.apu = Apu.init(&gb.io);

        // Initialize peripherals
        gb.timer = Timer.init(&gb.io);
        gb.joypad = Joypad.init(&gb.io);

        // Wire PPU and APU to MMU
        gb.mmu.setPpu(&gb.ppu);
        gb.mmu.setApu(&gb.apu);

        // Frame cycle counter
        gb.frame_cycles = 0;

        return gb;
    }

    /// Clean up resources
    pub fn deinit(self: *GameBoy) void {
        // Save SRAM if battery backed
        self.cartridge.saveSram() catch {};
        self.cartridge.deinit();
        self.allocator.destroy(self);
    }

    /// Load save file
    pub fn loadSave(self: *GameBoy, path: []const u8) void {
        self.cartridge.loadSave(path) catch {};
    }

    /// Run one frame (until VBlank)
    pub fn runFrame(self: *GameBoy) void {
        while (self.frame_cycles < CYCLES_PER_FRAME) {
            self.step();
        }
        self.frame_cycles -= CYCLES_PER_FRAME;
    }

    /// Run until frame is ready (alternative method)
    pub fn runUntilFrame(self: *GameBoy) void {
        while (!self.ppu.frame_ready) {
            self.step();
        }
    }

    /// Execute one CPU instruction and tick all components
    pub fn step(self: *GameBoy) void {
        // Execute one CPU instruction
        const cycles = self.cpu.step();

        // Tick timer
        self.timer.tick(cycles);

        // Tick PPU
        self.ppu.tick(cycles);

        // Tick APU
        self.apu.tick(cycles);

        // Process OAM DMA
        if (self.io.dma_active) {
            var i: u32 = 0;
            while (i < cycles / 4) : (i += 1) {
                self.mmu.tickOamDma();
            }
        }

        self.frame_cycles += cycles;
    }

    /// Set button state
    pub fn setButton(self: *GameBoy, button: Button, pressed: bool) void {
        self.joypad.setButton(button, pressed);
    }

    /// Get framebuffer for rendering
    pub fn getFramebuffer(self: *const GameBoy) []const u8 {
        return self.ppu.getFramebuffer();
    }

    /// Check if a frame is ready to display
    pub fn isFrameReady(self: *const GameBoy) bool {
        return self.ppu.frame_ready;
    }

    /// Take the frame (clears frame ready flag)
    pub fn takeFrame(self: *GameBoy) bool {
        return self.ppu.takeFrame();
    }

    /// Get audio samples
    pub fn getAudioSamples(self: *GameBoy) []const i16 {
        return self.apu.getBuffer();
    }

    /// Check if audio samples are available
    pub fn hasAudioSamples(self: *const GameBoy) bool {
        return self.apu.hasSamples();
    }

    /// Get game title
    pub fn getTitle(self: *const GameBoy) []const u8 {
        return self.cartridge.getTitle();
    }

    /// Check if running in GBC mode
    pub fn isGbcMode(self: *const GameBoy) bool {
        return self.io.gbc_mode;
    }
};
