const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const mod = b.addModule("monopoly", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
    });

    const exe = b.addExecutable(.{
        .name = "monopoly",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "monopoly", .module = mod },
            },
        }),
    });

    const raylib_dep = b.dependency("raylib_zig", .{ .target = target, .optimize = optimize });
    exe.root_module.addImport("raylib", raylib_dep.module("raylib"));
    exe.root_module.addImport("raygui", raylib_dep.module("raygui"));
    const raylib = raylib_dep.artifact("raylib");
    raylib.root_module.addCMacro("SUPPORT_FILEFORMAT_JPG", "1");
    exe.root_module.linkLibrary(raylib);

    if (target.result.os.tag == .macos) {
        // raylib does not pass its framework path on, and cross-compiling needs it to link.
        if (raylib_dep.builder.dependency("raylib", .{}).builder.lazyDependency("xcode_frameworks", .{})) |sdk| {
            exe.root_module.addSystemFrameworkPath(sdk.path("Frameworks"));
            exe.root_module.addLibraryPath(sdk.path("lib"));
        }
    }

    // Without this, Windows opens a console window next to the game.
    if (target.result.os.tag == .windows and optimize != .debug) exe.subsystem = .windows;

    b.installArtifact(exe);

    const run_step = b.step("run", "Run the app");

    const run_cmd = b.addRunArtifact(exe);
    run_step.dependOn(&run_cmd.step);

    run_cmd.step.dependOn(b.getInstallStep());

    run_cmd.addPassthruArgs();

    const mod_tests = b.addTest(.{
        .root_module = mod,
    });

    const run_mod_tests = b.addRunArtifact(mod_tests);

    const exe_tests = b.addTest(.{
        .root_module = exe.root_module,
    });

    const run_exe_tests = b.addRunArtifact(exe_tests);

    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&run_mod_tests.step);
    test_step.dependOn(&run_exe_tests.step);
}
