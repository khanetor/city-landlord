const std = @import("std");
const rl = @import("raylib");
const Theme = @import("rules").Theme;
const Pattern = @import("rules").Pattern;

const rate = 22050;
const bars = 8;
const steps_per_bar = 8;
var pcm: [rate * 32]i16 = undefined;

const Voice = enum { glass, strings, reeds };
const major = [7]u8{ 0, 2, 4, 5, 7, 9, 11 };
const minor = [7]u8{ 0, 2, 3, 5, 7, 9, 10 };
const pentatonic = [5]u8{ 0, 2, 4, 7, 9 };
const hirajoshi = [5]u8{ 0, 2, 3, 7, 8 };

const Score = struct { bpm: f32, root: u8, scale: []const u8, voice: Voice };

fn score(pattern: Pattern) Score {
    return switch (pattern) {
        .vietnam => .{ .bpm = 104, .root = 60, .scale = &pentatonic, .voice = .strings },
        .finland => .{ .bpm = 82, .root = 57, .scale = &minor, .voice = .glass },
        .usa => .{ .bpm = 96, .root = 60, .scale = &major, .voice = .reeds },
        .canada => .{ .bpm = 88, .root = 64, .scale = &major, .voice = .strings },
        .taiwan => .{ .bpm = 100, .root = 65, .scale = &pentatonic, .voice = .glass },
        .china => .{ .bpm = 90, .root = 62, .scale = &pentatonic, .voice = .strings },
        .japan => .{ .bpm = 78, .root = 62, .scale = &hirajoshi, .voice = .strings },
        .thailand => .{ .bpm = 116, .root = 65, .scale = &pentatonic, .voice = .glass },
        .sweden => .{ .bpm = 108, .root = 62, .scale = &minor, .voice = .strings },
        .germany => .{ .bpm = 94, .root = 57, .scale = &major, .voice = .strings },
        .france => .{ .bpm = 92, .root = 60, .scale = &major, .voice = .reeds },
        .switzerland => .{ .bpm = 106, .root = 65, .scale = &major, .voice = .glass },
        .czechia => .{ .bpm = 110, .root = 62, .scale = &major, .voice = .reeds },
        .ukraine => .{ .bpm = 98, .root = 64, .scale = &minor, .voice = .strings },
    };
}

pub const Music = struct {
    ready: bool = false,
    muted: bool = false,
    theme: ?*const Theme = null,
    sound: ?rl.Sound = null,

    pub fn init() Music {
        rl.initAudioDevice();
        return .{ .ready = rl.isAudioDeviceReady() };
    }

    pub fn deinit(m: *Music) void {
        if (m.sound) |s| rl.unloadSound(s);
        if (m.ready) rl.closeAudioDevice();
    }

    pub fn toggle(m: *Music) void {
        m.muted = !m.muted;
        if (m.sound) |s| {
            if (m.muted) rl.pauseSound(s) else rl.resumeSound(s);
        }
    }

    pub fn update(m: *Music, theme: *const Theme) void {
        if (!m.ready or m.muted) return;
        if (m.theme != theme) {
            if (m.sound) |s| rl.unloadSound(s);
            m.sound = null;
            m.theme = theme;
            const frames = render(score(theme.style.pattern), theme.name);
            const s = rl.loadSoundFromWave(.{ .frameCount = @intCast(frames), .sampleRate = rate, .sampleSize = 16, .channels = 1, .data = &pcm });
            if (rl.isSoundValid(s)) {
                m.sound = s;
                rl.setSoundVolume(s, 0.45);
            }
        }
        if (m.sound) |s| if (!rl.isSoundPlaying(s)) rl.playSound(s);
    }
};

fn frequency(s: Score, degree: usize, octave: f32) f32 {
    const n: f32 = @floatFromInt(@as(usize, s.root) + 12 * (degree / s.scale.len) + s.scale[degree % s.scale.len]);
    return 440 * std.math.exp2((n - 69) / 12 + octave);
}

fn note(out: []i16, first: usize, duration: usize, hz: f32, voice: Voice, volume: f32) void {
    const count = @min(duration, out.len - first);
    const phase_step = hz * std.math.tau / rate;
    for (out[first..][0..count], 0..) |*sample, i| {
        const t: f32 = @floatFromInt(i);
        const remaining: f32 = @floatFromInt(count - i - 1);
        const env = @min(1, @min(t / 260, remaining / 750)) * @exp(-2.7 * t / @as(f32, @floatFromInt(count)));
        const phase = t * phase_step;
        const wave = switch (voice) {
            .glass => @sin(phase) + 0.23 * @sin(phase * 2.76),
            .strings => @sin(phase) + 0.36 * @sin(phase * 2) + 0.14 * @sin(phase * 3),
            .reeds => @sin(phase) + 0.23 * @sin(phase * 3) + 0.15 * @sin(phase * 5),
        };
        sample.* += @intFromFloat(32000 * wave * env * volume);
    }
}

fn render(s: Score, city: []const u8) usize {
    const step: usize = @intFromFloat(rate * 30 / s.bpm);
    const out = pcm[0 .. bars * steps_per_bar * step];
    @memset(out, 0);
    var seed: u32 = 0;
    for (city) |ch| seed = seed *% 31 +% ch;

    const harmony = [bars]usize{ 0, 3, 1, 2, 0, 3, 2, 0 };
    const motif = [_]usize{ 2, 4, 1, 3, 2, 1, 4, 0 };
    const rhythm = [2][4]usize{ .{ 0, 2, 3, 6 }, .{ 0, 3, 5, 6 } };
    for (harmony, 0..) |root, bar| {
        const first = bar * steps_per_bar * step;
        for ([_]usize{ 0, 4 }, [_]usize{ 0, 2 }) |beat, offset| {
            note(out, first + beat * step, 4 * step, frequency(s, root + offset, -1), .glass, 0.17);
        }
        for ([_]usize{ 1, 3, 5, 7 }, [_]usize{ 2, 4, 2, 0 }) |beat, offset| {
            note(out, first + beat * step, 2 * step, frequency(s, root + offset, 0), s.voice, 0.095);
        }
        for (rhythm[(seed +% @as(u32, @intCast(bar))) % 2], 0..) |beat, i| {
            const degree = if (bar == bars - 1 and i == 3) 0 else root + motif[(i + bar * 2 + seed % 4) % motif.len];
            note(out, first + beat * step, 2 * step, frequency(s, degree, 0), s.voice, 0.20);
        }
    }
    return out.len;
}

test "generated tracks contain audio, with silent endpoints and different tempos" {
    const n = render(score(.japan), "Tokyo");
    try std.testing.expectEqual(0, pcm[0]);
    try std.testing.expectEqual(0, pcm[n - 1]);
    try std.testing.expect(std.mem.indexOfNone(i16, pcm[0..n], &.{0}) != null);
    try std.testing.expect(n > render(score(.thailand), "Bangkok"));
}
