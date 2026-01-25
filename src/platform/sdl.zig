//! SDL3 Platform Layer
//! Window creation, input handling, rendering, and audio

const std = @import("std");
const GameBoy = @import("../gameboy.zig").GameBoy;
const Button = @import("../gameboy.zig").Button;
const Ppu = @import("../graphics/ppu.zig");
const Apu = @import("../audio/apu.zig");

const c = @cImport({
    @cInclude("SDL3/SDL.h");
});

const SCALE: c_int = 4;
const WINDOW_WIDTH: c_int = @as(c_int, Ppu.SCREEN_WIDTH) * SCALE;
const WINDOW_HEIGHT: c_int = @as(c_int, Ppu.SCREEN_HEIGHT) * SCALE;

pub const SdlError = error{
    InitFailed,
    WindowCreationFailed,
    RendererCreationFailed,
    TextureCreationFailed,
    AudioDeviceFailed,
};

pub const Platform = struct {
    window: *c.SDL_Window,
    renderer: *c.SDL_Renderer,
    texture: *c.SDL_Texture,
    audio_device: c.SDL_AudioDeviceID,
    audio_stream: ?*c.SDL_AudioStream,

    pub fn init(title: [*:0]const u8) !Platform {
        if (!c.SDL_Init(c.SDL_INIT_VIDEO | c.SDL_INIT_AUDIO | c.SDL_INIT_EVENTS)) {
            std.debug.print("SDL Init failed: {s}\n", .{c.SDL_GetError()});
            return SdlError.InitFailed;
        }

        // Create window
        const window = c.SDL_CreateWindow(
            title,
            WINDOW_WIDTH,
            WINDOW_HEIGHT,
            c.SDL_WINDOW_RESIZABLE,
        ) orelse {
            std.debug.print("Window creation failed: {s}\n", .{c.SDL_GetError()});
            return SdlError.WindowCreationFailed;
        };

        // Create renderer
        const renderer = c.SDL_CreateRenderer(window, null) orelse {
            std.debug.print("Renderer creation failed: {s}\n", .{c.SDL_GetError()});
            c.SDL_DestroyWindow(window);
            return SdlError.RendererCreationFailed;
        };

        // Set scaling quality
        _ = c.SDL_SetRenderLogicalPresentation(
            renderer,
            Ppu.SCREEN_WIDTH,
            Ppu.SCREEN_HEIGHT,
            c.SDL_LOGICAL_PRESENTATION_LETTERBOX,
        );

        // Create texture
        const texture = c.SDL_CreateTexture(
            renderer,
            c.SDL_PIXELFORMAT_RGB24,
            c.SDL_TEXTUREACCESS_STREAMING,
            Ppu.SCREEN_WIDTH,
            Ppu.SCREEN_HEIGHT,
        ) orelse {
            std.debug.print("Texture creation failed: {s}\n", .{c.SDL_GetError()});
            c.SDL_DestroyRenderer(renderer);
            c.SDL_DestroyWindow(window);
            return SdlError.TextureCreationFailed;
        };

        // Initialize audio
        var audio_spec = c.SDL_AudioSpec{
            .format = c.SDL_AUDIO_S16,
            .channels = 2,
            .freq = @intCast(Apu.SAMPLE_RATE),
        };

        const audio_stream = c.SDL_OpenAudioDeviceStream(
            c.SDL_AUDIO_DEVICE_DEFAULT_PLAYBACK,
            &audio_spec,
            null,
            null,
        );

        var audio_device: c.SDL_AudioDeviceID = 0;
        if (audio_stream) |stream| {
            audio_device = c.SDL_GetAudioStreamDevice(stream);
            _ = c.SDL_ResumeAudioStreamDevice(stream);
        }

        return Platform{
            .window = window,
            .renderer = renderer,
            .texture = texture,
            .audio_device = audio_device,
            .audio_stream = audio_stream,
        };
    }

    pub fn deinit(self: *Platform) void {
        if (self.audio_stream) |stream| {
            c.SDL_DestroyAudioStream(stream);
        }
        c.SDL_DestroyTexture(self.texture);
        c.SDL_DestroyRenderer(self.renderer);
        c.SDL_DestroyWindow(self.window);
        c.SDL_Quit();
    }

    /// Process SDL events, returns false if should quit
    pub fn pollEvents(self: *Platform, gb: *GameBoy) bool {
        _ = self;
        var event: c.SDL_Event = undefined;

        while (c.SDL_PollEvent(&event)) {
            switch (event.type) {
                c.SDL_EVENT_QUIT => return false,

                c.SDL_EVENT_KEY_DOWN, c.SDL_EVENT_KEY_UP => {
                    const pressed = event.type == c.SDL_EVENT_KEY_DOWN;
                    const key = event.key.key;

                    // Handle escape to quit
                    if (key == c.SDLK_ESCAPE and pressed) {
                        return false;
                    }

                    // Map keys to buttons
                    if (mapKey(key)) |button| {
                        gb.setButton(button, pressed);
                    }
                },

                else => {},
            }
        }

        return true;
    }

    /// Render framebuffer to screen
    pub fn render(self: *Platform, framebuffer: []const u8) void {
        _ = c.SDL_UpdateTexture(
            self.texture,
            null,
            @ptrCast(framebuffer.ptr),
            Ppu.SCREEN_WIDTH * 3,
        );

        _ = c.SDL_RenderClear(self.renderer);
        _ = c.SDL_RenderTexture(self.renderer, self.texture, null, null);
        _ = c.SDL_RenderPresent(self.renderer);
    }

    /// Queue audio samples
    pub fn queueAudio(self: *Platform, samples: []const i16) void {
        if (self.audio_stream) |stream| {
            const bytes = std.mem.sliceAsBytes(samples);
            _ = c.SDL_PutAudioStreamData(stream, bytes.ptr, @intCast(bytes.len));
        }
    }

    /// Get queued audio size
    pub fn getQueuedAudio(self: *Platform) usize {
        if (self.audio_stream) |stream| {
            const queued = c.SDL_GetAudioStreamAvailable(stream);
            return if (queued > 0) @intCast(queued) else 0;
        }
        return 0;
    }

    /// Delay for frame timing
    pub fn delay(ms: u32) void {
        c.SDL_Delay(ms);
    }

    /// Get current ticks in milliseconds
    pub fn getTicks() u64 {
        return c.SDL_GetTicks();
    }
};

fn mapKey(key: c.SDL_Keycode) ?Button {
    return switch (key) {
        c.SDLK_Z, c.SDLK_J => .a,
        c.SDLK_X, c.SDLK_K => .b,
        c.SDLK_RETURN => .start,
        c.SDLK_BACKSPACE, c.SDLK_RSHIFT => .select,
        c.SDLK_UP, c.SDLK_W => .up,
        c.SDLK_DOWN, c.SDLK_S => .down,
        c.SDLK_LEFT, c.SDLK_A => .left,
        c.SDLK_RIGHT, c.SDLK_D => .right,
        else => null,
    };
}
