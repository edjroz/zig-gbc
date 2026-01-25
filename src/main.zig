//! Game Boy Color Emulator - Main Entry Point
//! Clean architecture implementation with SDL3 frontend

const std = @import("std");
const GameBoy = @import("gameboy.zig").GameBoy;
const Platform = @import("platform/sdl.zig").Platform;
const Apu = @import("audio/apu.zig");

const TARGET_FPS: u64 = 60;
const FRAME_TIME_MS: u64 = 1000 / TARGET_FPS;
const AUDIO_BUFFER_LOW: usize = Apu.BUFFER_SIZE * 2; // Bytes

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    // Parse arguments
    const args = try std.process.argsAlloc(allocator);
    defer std.process.argsFree(allocator, args);

    if (args.len < 2) {
        std.debug.print("Usage: {s} <rom_file>\n", .{args[0]});
        std.debug.print("\nControls:\n", .{});
        std.debug.print("  Arrow keys / WASD - D-pad\n", .{});
        std.debug.print("  Z / J              - A button\n", .{});
        std.debug.print("  X / K              - B button\n", .{});
        std.debug.print("  Enter              - Start\n", .{});
        std.debug.print("  Backspace / RShift - Select\n", .{});
        std.debug.print("  Escape             - Quit\n", .{});
        return;
    }

    const rom_path = args[1];

    // Load ROM file
    const rom_data = std.fs.cwd().readFileAlloc(allocator, rom_path, 8 * 1024 * 1024) catch |err| {
        std.debug.print("Failed to load ROM: {s}\n", .{rom_path});
        std.debug.print("Error: {}\n", .{err});
        return;
    };
    defer allocator.free(rom_data);

    // Create GameBoy instance
    var gb = try GameBoy.create(allocator, rom_data);
    defer gb.deinit();

    // Load save file if exists
    const save_path = try getSavePath(allocator, rom_path);
    defer allocator.free(save_path);
    gb.loadSave(save_path);

    // Build window title
    const title = gb.getTitle();
    const mode_str: []const u8 = if (gb.isGbcMode()) " [GBC]" else " [DMG]";
    const window_title_slice = try std.fmt.allocPrint(allocator, "zig-gbc - {s}{s}", .{ title, mode_str });
    defer allocator.free(window_title_slice);

    // Create null-terminated title for SDL
    var window_title_buf: [256]u8 = undefined;
    const window_title_len = @min(window_title_slice.len, window_title_buf.len - 1);
    @memcpy(window_title_buf[0..window_title_len], window_title_slice[0..window_title_len]);
    window_title_buf[window_title_len] = 0;
    const window_title: [*:0]const u8 = window_title_buf[0..window_title_len :0];

    std.debug.print("Loaded: {s}\n", .{title});
    std.debug.print("Mode: {s}\n", .{if (gb.isGbcMode()) "Game Boy Color" else "Game Boy"});

    // Initialize SDL platform
    var platform = Platform.init(window_title) catch |err| {
        std.debug.print("Failed to initialize SDL: {}\n", .{err});
        return;
    };
    defer platform.deinit();

    // Main loop
    var running = true;
    var last_frame_time = Platform.getTicks();

    while (running) {
        const frame_start = Platform.getTicks();

        // Process input
        running = platform.pollEvents(gb);

        // Run emulation for one frame
        gb.runFrame();

        // Render if frame ready
        if (gb.takeFrame()) {
            platform.render(gb.getFramebuffer());
        }

        // Queue audio if buffer is low
        if (platform.getQueuedAudio() < AUDIO_BUFFER_LOW) {
            const samples = gb.getAudioSamples();
            if (samples.len > 0) {
                platform.queueAudio(samples);
            }
        }

        // Frame timing
        const frame_end = Platform.getTicks();
        const frame_duration = frame_end - frame_start;

        if (frame_duration < FRAME_TIME_MS) {
            Platform.delay(@truncate(FRAME_TIME_MS - frame_duration));
        }

        // FPS tracking (optional debug)
        const current_time = Platform.getTicks();
        if (current_time - last_frame_time >= 1000) {
            last_frame_time = current_time;
        }
    }

    // Save SRAM on exit
    gb.cartridge.saveSram() catch |err| {
        std.debug.print("Failed to save: {}\n", .{err});
    };
}

fn getSavePath(allocator: std.mem.Allocator, rom_path: []const u8) ![]const u8 {
    // Replace extension with .sav
    const base = std.fs.path.stem(rom_path);
    const dir = std.fs.path.dirname(rom_path) orelse ".";
    return try std.fmt.allocPrint(allocator, "{s}/{s}.sav", .{ dir, base });
}

test "basic test" {
    // Placeholder for tests
    try std.testing.expect(true);
}
