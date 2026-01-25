//! Picture Processing Unit
//! Handles LCD rendering with accurate mode timing

const std = @import("std");
const IoRegisters = @import("../memory/io_registers.zig").IoRegisters;
const Mmu = @import("../memory/mmu.zig").Mmu;
const Interrupt = @import("../memory/io_registers.zig").Interrupt;

pub const SCREEN_WIDTH: usize = 160;
pub const SCREEN_HEIGHT: usize = 144;
const DOTS_PER_LINE: u32 = 456;
const LINES_PER_FRAME: u32 = 154;
const VBLANK_START: u8 = 144;

/// PPU Mode
pub const Mode = enum(u2) {
    hblank = 0,
    vblank = 1,
    oam_scan = 2,
    drawing = 3,
};

/// Sprite entry from OAM
const Sprite = struct {
    y: u8,
    x: u8,
    tile: u8,
    flags: SpriteFlags,
    oam_index: u8,
};

const SpriteFlags = packed struct(u8) {
    cgb_palette: u3 = 0,
    cgb_vram_bank: bool = false,
    dmg_palette: bool = false,
    x_flip: bool = false,
    y_flip: bool = false,
    priority: bool = false, // false = above BG, true = behind BG colors 1-3
};

pub const Ppu = struct {
    io: *IoRegisters,
    mmu: *Mmu,

    /// Current dot within the scanline (0-455)
    dot: u32 = 0,

    /// Variable mode 3 end dot (depends on sprites, scroll, window)
    mode3_end_dot: u32 = 252,

    /// Sprites for current scanline (max 10)
    line_sprites: [10]Sprite = undefined,
    sprite_count: u8 = 0,

    /// Window internal line counter
    window_line: u8 = 0,
    window_triggered: bool = false,

    /// Frame buffer (RGB888)
    framebuffer: [SCREEN_HEIGHT][SCREEN_WIDTH][3]u8 = undefined,

    /// Frame ready flag
    frame_ready: bool = false,

    /// Previous STAT interrupt line (for edge detection)
    stat_line: bool = false,

    pub fn init(io: *IoRegisters, mmu: *Mmu) Ppu {
        var ppu = Ppu{
            .io = io,
            .mmu = mmu,
        };
        @memset(@as(*[SCREEN_HEIGHT * SCREEN_WIDTH * 3]u8, @ptrCast(&ppu.framebuffer)), 0xFF);
        return ppu;
    }

    /// Called when LCD is turned off
    pub fn lcdOff(self: *Ppu) void {
        self.dot = 0;
        self.io.ly = 0;
        self.io.stat.mode = 0;
        self.window_line = 0;
        self.window_triggered = false;
        // Clear framebuffer to white
        @memset(@as(*[SCREEN_HEIGHT * SCREEN_WIDTH * 3]u8, @ptrCast(&self.framebuffer)), 0xFF);
    }

    /// Tick PPU by given number of T-cycles
    pub fn tick(self: *Ppu, cycles: u32) void {
        if (!self.io.lcdc.lcd_enable) return;

        var remaining = cycles;
        while (remaining > 0) {
            remaining -= 1;
            self.updateMode();    // Check mode at CURRENT dot value
            self.dot += 1;        // Then increment

            if (self.dot >= DOTS_PER_LINE) {
                self.dot = 0;
                self.io.ly = (self.io.ly + 1) % @as(u8, @truncate(LINES_PER_FRAME));

                if (self.io.ly == 0) {
                    self.window_line = 0;
                    self.window_triggered = false;
                }
            }
        }
    }

    fn updateMode(self: *Ppu) void {
        const ly = self.io.ly;
        const old_mode: Mode = @enumFromInt(self.io.stat.mode);
        var new_mode = old_mode;

        if (ly >= VBLANK_START) {
            // V-Blank (lines 144-153)
            new_mode = .vblank;
        } else {
            // Active lines
            if (self.dot == 0) {
                new_mode = .oam_scan;
            } else if (self.dot == 80) {
                new_mode = .drawing;
                self.calculateMode3Duration();
            } else if (self.dot == self.mode3_end_dot) {
                new_mode = .hblank;
                self.renderScanline();
            }
        }

        // Handle mode transitions
        if (new_mode != old_mode) {
            self.io.stat.mode = @intFromEnum(new_mode);

            switch (new_mode) {
                .hblank => {
                    // Perform HDMA block if active
                    _ = self.mmu.tickHdma(true);
                },
                .vblank => {
                    if (ly == VBLANK_START) {
                        self.io.requestInterrupt(.vblank);
                        self.frame_ready = true;
                    }
                },
                .oam_scan => {
                    self.scanOam();
                },
                .drawing => {},
            }
        }

        // LYC check
        self.io.stat.lyc_eq_ly = (ly == self.io.lyc);

        // STAT interrupt (rising edge)
        const stat_sources =
            (self.io.stat.hblank_int and new_mode == .hblank) or
            (self.io.stat.vblank_int and new_mode == .vblank) or
            (self.io.stat.oam_int and new_mode == .oam_scan) or
            (self.io.stat.lyc_int and self.io.stat.lyc_eq_ly);

        if (stat_sources and !self.stat_line) {
            self.io.requestInterrupt(.lcd_stat);
        }
        self.stat_line = stat_sources;
    }

    /// Calculate Mode 3 duration based on sprites, scroll, and window
    fn calculateMode3Duration(self: *Ppu) void {
        var duration: u32 = 172; // Base duration

        // Add sprite penalty (roughly 6 cycles per sprite, more complex in reality)
        duration += @as(u32, self.sprite_count) * 6;

        // SCX penalty (0-7 additional cycles)
        duration += self.io.scx & 0x07;

        // Window penalty
        if (self.io.lcdc.window_enable and
            self.io.ly >= self.io.wy and
            self.io.wx <= 166)
        {
            duration += 6;
        }

        self.mode3_end_dot = 80 + duration;

        // Clamp to reasonable bounds
        if (self.mode3_end_dot > 369) {
            self.mode3_end_dot = 369;
        }
    }

    /// Scan OAM for sprites on current scanline
    fn scanOam(self: *Ppu) void {
        self.sprite_count = 0;
        const sprite_height: u8 = if (self.io.lcdc.obj_size) 16 else 8;
        const ly = self.io.ly;

        var i: usize = 0;
        while (i < 40 and self.sprite_count < 10) : (i += 1) {
            const oam_addr = i * 4;
            const y = self.mmu.oam[oam_addr];
            const x = self.mmu.oam[oam_addr + 1];

            // Sprite Y is offset by 16
            const sprite_top = @as(i16, y) - 16;
            const sprite_bottom = sprite_top + sprite_height;

            if (ly >= sprite_top and ly < sprite_bottom) {
                self.line_sprites[self.sprite_count] = Sprite{
                    .y = y,
                    .x = x,
                    .tile = self.mmu.oam[oam_addr + 2],
                    .flags = @bitCast(self.mmu.oam[oam_addr + 3]),
                    .oam_index = @truncate(i),
                };
                self.sprite_count += 1;
            }
        }

        // Sort sprites by X coordinate (lower X = higher priority)
        // In DMG mode, OAM order is tiebreaker; in GBC mode it's the only factor
        if (!self.io.gbc_mode) {
            std.sort.insertion(Sprite, self.line_sprites[0..self.sprite_count], {}, struct {
                fn cmp(_: void, a: Sprite, b: Sprite) bool {
                    if (a.x == b.x) return a.oam_index < b.oam_index;
                    return a.x < b.x;
                }
            }.cmp);
        }
    }

    /// Render a single scanline
    fn renderScanline(self: *Ppu) void {
        const ly = self.io.ly;
        if (ly >= SCREEN_HEIGHT) return;

        // Track BG priority for sprite rendering
        var bg_priority: [SCREEN_WIDTH]bool = [_]bool{false} ** SCREEN_WIDTH;
        var bg_colors: [SCREEN_WIDTH]u2 = [_]u2{0} ** SCREEN_WIDTH;

        // Render background
        if (self.io.lcdc.bg_window_enable or self.io.gbc_mode) {
            self.renderBackground(ly, &bg_priority, &bg_colors);
        } else {
            // BG disabled on DMG - fill with color 0
            for (0..SCREEN_WIDTH) |x| {
                self.setPixel(x, ly, self.getBgColor(0, 0));
            }
        }

        // Render window
        if (self.io.lcdc.window_enable and self.io.lcdc.bg_window_enable) {
            if (ly >= self.io.wy and self.io.wx <= 166) {
                self.renderWindow(ly, &bg_priority, &bg_colors);
            }
        }

        // Render sprites
        if (self.io.lcdc.obj_enable) {
            self.renderSprites(ly, &bg_priority, &bg_colors);
        }
    }

    fn renderBackground(self: *Ppu, ly: u8, bg_priority: *[SCREEN_WIDTH]bool, bg_colors: *[SCREEN_WIDTH]u2) void {
        const tile_map_base: u16 = if (self.io.lcdc.bg_tile_map) 0x9C00 else 0x9800;
        const tile_data_base: u16 = if (self.io.lcdc.bg_window_tile_data) 0x8000 else 0x8800;
        const signed_tile = !self.io.lcdc.bg_window_tile_data;

        const y_pos = @as(u16, ly) +% self.io.scy;
        const tile_row = (y_pos / 8) & 31;
        const fine_y = @as(u3, @truncate(y_pos & 7));

        for (0..SCREEN_WIDTH) |screen_x| {
            const x_pos = @as(u16, @truncate(screen_x)) +% self.io.scx;
            const tile_col = (x_pos / 8) & 31;
            const fine_x: u3 = @truncate(7 - (x_pos & 7));

            const map_addr = tile_map_base + tile_row * 32 + tile_col;
            const tile_idx = self.mmu.vram[0][map_addr - 0x8000];

            // GBC attributes
            var vram_bank: u1 = 0;
            var cgb_palette: u3 = 0;
            var x_flip = false;
            var y_flip = false;
            var bg_prio = false;

            if (self.io.gbc_mode) {
                const attr = self.mmu.vram[1][map_addr - 0x8000];
                cgb_palette = @truncate(attr & 0x07);
                vram_bank = @truncate((attr >> 3) & 1);
                x_flip = (attr & 0x20) != 0;
                y_flip = (attr & 0x40) != 0;
                bg_prio = (attr & 0x80) != 0;
            }

            const actual_fine_y: u3 = if (y_flip) 7 - fine_y else fine_y;
            const actual_fine_x: u3 = if (x_flip) 7 - fine_x else fine_x;

            const tile_addr: u16 = if (signed_tile)
                @as(u16, @intCast(@as(i32, 0x9000) + @as(i32, @as(i8, @bitCast(tile_idx))) * 16))
            else
                tile_data_base + @as(u16, tile_idx) * 16;

            const row_addr = tile_addr + @as(u16, actual_fine_y) * 2;
            const lo = self.mmu.vram[vram_bank][row_addr - 0x8000];
            const hi = self.mmu.vram[vram_bank][row_addr + 1 - 0x8000];

            const color_bit = @as(u8, 1) << actual_fine_x;
            const color_idx: u2 = @truncate(((hi & color_bit) >> actual_fine_x) << 1 |
                ((lo & color_bit) >> actual_fine_x));

            bg_colors[screen_x] = color_idx;
            bg_priority[screen_x] = bg_prio;

            const color = self.getBgColor(cgb_palette, color_idx);
            self.setPixel(screen_x, ly, color);
        }
    }

    fn renderWindow(self: *Ppu, ly: u8, bg_priority: *[SCREEN_WIDTH]bool, bg_colors: *[SCREEN_WIDTH]u2) void {
        const wx = @as(i16, self.io.wx) - 7;
        if (wx >= SCREEN_WIDTH) return;

        const tile_map_base: u16 = if (self.io.lcdc.window_tile_map) 0x9C00 else 0x9800;
        const tile_data_base: u16 = if (self.io.lcdc.bg_window_tile_data) 0x8000 else 0x8800;
        const signed_tile = !self.io.lcdc.bg_window_tile_data;

        const tile_row = @as(u16, self.window_line) / 8;
        const fine_y: u3 = @truncate(self.window_line & 7);

        var window_drawn = false;
        const start_x: usize = if (wx < 0) 0 else @intCast(wx);

        for (start_x..SCREEN_WIDTH) |screen_x| {
            const win_x = @as(i16, @intCast(screen_x)) - wx;
            if (win_x < 0) continue;

            window_drawn = true;
            const tile_col = @as(u16, @intCast(win_x)) / 8;
            const fine_x: u3 = @truncate(7 - (@as(u16, @intCast(win_x)) & 7));

            const map_addr = tile_map_base + tile_row * 32 + tile_col;
            const tile_idx = self.mmu.vram[0][map_addr - 0x8000];

            var vram_bank: u1 = 0;
            var cgb_palette: u3 = 0;
            var x_flip = false;
            var y_flip = false;
            var bg_prio = false;

            if (self.io.gbc_mode) {
                const attr = self.mmu.vram[1][map_addr - 0x8000];
                cgb_palette = @truncate(attr & 0x07);
                vram_bank = @truncate((attr >> 3) & 1);
                x_flip = (attr & 0x20) != 0;
                y_flip = (attr & 0x40) != 0;
                bg_prio = (attr & 0x80) != 0;
            }

            const actual_fine_y: u3 = if (y_flip) 7 - fine_y else fine_y;
            const actual_fine_x: u3 = if (x_flip) 7 - fine_x else fine_x;

            const tile_addr: u16 = if (signed_tile)
                @as(u16, @intCast(@as(i32, 0x9000) + @as(i32, @as(i8, @bitCast(tile_idx))) * 16))
            else
                tile_data_base + @as(u16, tile_idx) * 16;

            const row_addr = tile_addr + @as(u16, actual_fine_y) * 2;
            const lo = self.mmu.vram[vram_bank][row_addr - 0x8000];
            const hi = self.mmu.vram[vram_bank][row_addr + 1 - 0x8000];

            const color_bit = @as(u8, 1) << actual_fine_x;
            const color_idx: u2 = @truncate(((hi & color_bit) >> actual_fine_x) << 1 |
                ((lo & color_bit) >> actual_fine_x));

            bg_colors[screen_x] = color_idx;
            bg_priority[screen_x] = bg_prio;

            const color = self.getBgColor(cgb_palette, color_idx);
            self.setPixel(screen_x, ly, color);
        }

        if (window_drawn) {
            self.window_line += 1;
        }
    }

    fn renderSprites(self: *Ppu, ly: u8, bg_priority: *[SCREEN_WIDTH]bool, bg_colors: *[SCREEN_WIDTH]u2) void {
        const sprite_height: u8 = if (self.io.lcdc.obj_size) 16 else 8;

        // Render in reverse order (lower priority first, will be overwritten by higher)
        var i: usize = self.sprite_count;
        while (i > 0) {
            i -= 1;
            const sprite = self.line_sprites[i];

            const sprite_x = @as(i16, sprite.x) - 8;
            const sprite_y = @as(i16, sprite.y) - 16;

            var tile_idx = sprite.tile;
            if (self.io.lcdc.obj_size) {
                tile_idx &= 0xFE; // Ignore bit 0 for 8x16 sprites
            }

            var row = @as(u8, @intCast(@as(i16, ly) - sprite_y));
            if (sprite.flags.y_flip) {
                row = sprite_height - 1 - row;
            }

            // Adjust tile for 8x16 sprites
            if (row >= 8) {
                tile_idx += 1;
                row -= 8;
            }

            const vram_bank: u1 = if (self.io.gbc_mode and sprite.flags.cgb_vram_bank) 1 else 0;
            const tile_addr = @as(u16, tile_idx) * 16 + @as(u16, row) * 2;
            const lo = self.mmu.vram[vram_bank][tile_addr];
            const hi = self.mmu.vram[vram_bank][tile_addr + 1];

            for (0..8) |px| {
                const screen_x = sprite_x + @as(i16, @intCast(px));
                if (screen_x < 0 or screen_x >= SCREEN_WIDTH) continue;

                const sx: usize = @intCast(screen_x);

                var bit: u3 = @truncate(7 - px);
                if (sprite.flags.x_flip) {
                    bit = @truncate(px);
                }

                const color_bit = @as(u8, 1) << bit;
                const color_idx: u2 = @truncate(((hi & color_bit) >> bit) << 1 |
                    ((lo & color_bit) >> bit));

                // Color 0 is transparent
                if (color_idx == 0) continue;

                // Priority check
                if (self.io.gbc_mode) {
                    // GBC priority: BG priority > sprite priority > BG color
                    if (self.io.lcdc.bg_window_enable) {
                        if (bg_priority[sx] and bg_colors[sx] != 0) continue;
                        if (sprite.flags.priority and bg_colors[sx] != 0) continue;
                    }
                } else {
                    // DMG priority
                    if (sprite.flags.priority and bg_colors[sx] != 0) continue;
                }

                const color = self.getObjColor(sprite, color_idx);
                self.setPixel(sx, ly, color);
            }
        }
    }

    fn getBgColor(self: *const Ppu, palette: u3, color_idx: u2) [3]u8 {
        if (self.io.gbc_mode) {
            return self.getCgbColor(self.io.bcpd[0..64], palette, color_idx);
        } else {
            return self.getDmgColor(self.io.bgp, color_idx);
        }
    }

    fn getObjColor(self: *const Ppu, sprite: Sprite, color_idx: u2) [3]u8 {
        if (self.io.gbc_mode) {
            return self.getCgbColor(self.io.ocpd[0..64], sprite.flags.cgb_palette, color_idx);
        } else {
            const palette = if (sprite.flags.dmg_palette) self.io.obp1 else self.io.obp0;
            return self.getDmgColor(palette, color_idx);
        }
    }

    fn getDmgColor(self: *const Ppu, palette: u8, color_idx: u2) [3]u8 {
        _ = self;
        const shade: u2 = @truncate((palette >> (@as(u3, color_idx) * 2)) & 0x03);
        const intensity: u8 = switch (shade) {
            0 => 0xFF, // White
            1 => 0xAA, // Light gray
            2 => 0x55, // Dark gray
            3 => 0x00, // Black
        };
        return .{ intensity, intensity, intensity };
    }

    fn getCgbColor(self: *const Ppu, palette_data: []const u8, palette: u3, color_idx: u2) [3]u8 {
        _ = self;
        const offset = @as(usize, palette) * 8 + @as(usize, color_idx) * 2;
        const lo = palette_data[offset];
        const hi = palette_data[offset + 1];
        const rgb555: u16 = @as(u16, hi) << 8 | lo;

        // Convert RGB555 to RGB888
        const r5: u8 = @truncate(rgb555 & 0x1F);
        const g5: u8 = @truncate((rgb555 >> 5) & 0x1F);
        const b5: u8 = @truncate((rgb555 >> 10) & 0x1F);

        return .{
            (r5 << 3) | (r5 >> 2),
            (g5 << 3) | (g5 >> 2),
            (b5 << 3) | (b5 >> 2),
        };
    }

    fn setPixel(self: *Ppu, x: usize, y: u8, color: [3]u8) void {
        self.framebuffer[y][x] = color;
    }

    /// Get framebuffer as flat slice for SDL
    pub fn getFramebuffer(self: *const Ppu) []const u8 {
        return @as([*]const u8, @ptrCast(&self.framebuffer))[0 .. SCREEN_WIDTH * SCREEN_HEIGHT * 3];
    }

    /// Clear frame ready flag and return whether a frame was ready
    pub fn takeFrame(self: *Ppu) bool {
        const ready = self.frame_ready;
        self.frame_ready = false;
        return ready;
    }
};
