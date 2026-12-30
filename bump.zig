//! shepherd-bump — first-party dependency bumper for Shepherd (SH-001).
//!
//! Modes:
//!   shepherd-bump --list                        List pinned `uses:` refs in the repo.
//!   shepherd-bump --check                       Query upstream tags; print bump plan. (TODO)
//!   shepherd-bump --pr                          Open PRs for bumpable deps. (TODO)
//!   shepherd-bump --verify-dependabot           Verify .github/dependabot.yml presence+shape (SH-011).
//!   shepherd-bump --verify-contract             Verify Makefile exposes the 8 SH-014 contract targets (SH-017).
//!   shepherd-bump --verify-sha-pin              Verify every uses: ref in .github/ is 40-hex SHA-pinned (SH-030).
//!   shepherd-bump --verify-prepush              Verify a pre-push config runs `make hook-push` AND PUSH_STEPS resolves to the canonical fast tier `lint check-docs` / npm `check verify-changelog` (SH-033, SH-064).
//!   shepherd-bump --verify-precommit            Verify a pre-commit config runs `make hook-commit` AND COMMIT_STEPS resolves to the canonical thin tier (mandatory secret-scan-staged; no heavy type/test*/build/verify-chain tokens) (SH-065).
//!   shepherd-bump --verify-timeouts             Verify ci-{branch,patch,release,nightly}.yml jobs cap timeout-minutes to tier budgets (SH-039).
//!
//! Flags:
//!   --root PATH         Repo root (default: cwd).
//!   --ecosystem NAME    Only `gh-actions` is supported (bump modes only).
//!
//! Exit codes: 0 ok, 1 cannot open root / I/O, 2 usage,
//!             3 dependabot.yml OR Makefile missing OR no pre-push config file OR tier workflow missing,
//!             4 dependabot.yml malformed OR contract target missing OR unpinned uses: ref OR pre-push doesn't call `make hook-push` OR timeout-minutes missing/over-budget.
//!
//! See docs/stories/SH-001-retire-renovate.md,
//!     docs/stories/SH-011-dependabot-enforce-automerge.md,
//!     docs/stories/SH-017-verify-contract.md,
//!     docs/stories/SH-030-fleet-sha-pin-sweep.md,
//!     docs/stories/SH-033-fleet-prepush-convergence.md,
//!     docs/stories/SH-064-fleet-push-tier-alignment.md,
//!     docs/stories/SH-039-verify-timeouts.md.

const std = @import("std");

const Mode = enum { list, check, pr, verify_dependabot, verify_contract, verify_sha_pin, verify_prepush, verify_precommit, verify_timeouts, verify_secret_scan, help };

const Options = struct {
    mode: Mode = .help,
    root: []const u8 = ".",
    ecosystem: []const u8 = "gh-actions",
};

const UsesRef = struct {
    file: []u8,
    owner: []u8,
    repo: []u8,
    sha: []u8,
    version: []u8,

    fn deinit(self: UsesRef, allocator: std.mem.Allocator) void {
        allocator.free(self.file);
        allocator.free(self.owner);
        allocator.free(self.repo);
        allocator.free(self.sha);
        allocator.free(self.version);
    }
};

fn printUsage() void {
    const msg =
        \\usage: shepherd-bump --list                 [--root PATH] [--ecosystem gh-actions]
        \\       shepherd-bump --check                [--root PATH] [--ecosystem gh-actions]  (TODO)
        \\       shepherd-bump --pr                   [--root PATH] [--ecosystem gh-actions]  (TODO)
        \\       shepherd-bump --verify-dependabot    [--root PATH]
        \\       shepherd-bump --verify-contract      [--root PATH]
        \\       shepherd-bump --verify-sha-pin       [--root PATH]
        \\       shepherd-bump --verify-prepush       [--root PATH]
        \\       shepherd-bump --verify-precommit     [--root PATH]
        \\       shepherd-bump --verify-timeouts      [--root PATH]
        \\       shepherd-bump --verify-secret-scan   [--root PATH]
        \\
    ;
    std.debug.print("{s}", .{msg});
}

fn parseArgs(args: []const []const u8) !Options {
    var opts = Options{};
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--list")) {
            opts.mode = .list;
        } else if (std.mem.eql(u8, a, "--check")) {
            opts.mode = .check;
        } else if (std.mem.eql(u8, a, "--pr")) {
            opts.mode = .pr;
        } else if (std.mem.eql(u8, a, "--verify-dependabot")) {
            opts.mode = .verify_dependabot;
        } else if (std.mem.eql(u8, a, "--verify-contract")) {
            opts.mode = .verify_contract;
        } else if (std.mem.eql(u8, a, "--verify-sha-pin")) {
            opts.mode = .verify_sha_pin;
        } else if (std.mem.eql(u8, a, "--verify-prepush")) {
            opts.mode = .verify_prepush;
        } else if (std.mem.eql(u8, a, "--verify-precommit")) {
            opts.mode = .verify_precommit;
        } else if (std.mem.eql(u8, a, "--verify-timeouts")) {
            opts.mode = .verify_timeouts;
        } else if (std.mem.eql(u8, a, "--verify-secret-scan")) {
            opts.mode = .verify_secret_scan;
        } else if (std.mem.eql(u8, a, "--help") or std.mem.eql(u8, a, "-h")) {
            opts.mode = .help;
        } else if (std.mem.eql(u8, a, "--root")) {
            i += 1;
            if (i >= args.len) return error.MissingArgValue;
            opts.root = args[i];
        } else if (std.mem.eql(u8, a, "--ecosystem")) {
            i += 1;
            if (i >= args.len) return error.MissingArgValue;
            opts.ecosystem = args[i];
        } else {
            return error.UnknownArg;
        }
    }
    return opts;
}

fn isHex40(s: []const u8) bool {
    if (s.len != 40) return false;
    for (s) |c| {
        const hex = (c >= '0' and c <= '9') or (c >= 'a' and c <= 'f');
        if (!hex) return false;
    }
    return true;
}

fn isIdentChar(c: u8) bool {
    return (c >= 'a' and c <= 'z') or
        (c >= 'A' and c <= 'Z') or
        (c >= '0' and c <= '9') or
        c == '-' or c == '_' or c == '.';
}

/// Parse a single workflow line for a pinned `uses:` reference.
/// Returns null if the line is not a (SHA-)pinned uses: line.
/// Shapes accepted (whitespace flexible):
///     - uses: owner/repo@<40hex>  # vX.Y.Z
///       uses: owner/repo@<40hex>
fn parseUsesLine(
    allocator: std.mem.Allocator,
    file_path: []const u8,
    line: []const u8,
) !?UsesRef {
    var p: usize = 0;

    // Skip leading whitespace.
    while (p < line.len and (line[p] == ' ' or line[p] == '\t')) p += 1;

    // Optional leading "- "
    if (p < line.len and line[p] == '-') {
        p += 1;
        while (p < line.len and (line[p] == ' ' or line[p] == '\t')) p += 1;
    }

    // "uses:"
    const keyword = "uses:";
    if (p + keyword.len > line.len) return null;
    if (!std.mem.eql(u8, line[p .. p + keyword.len], keyword)) return null;
    p += keyword.len;

    // Whitespace.
    var saw_ws = false;
    while (p < line.len and (line[p] == ' ' or line[p] == '\t')) : (p += 1) saw_ws = true;
    if (!saw_ws) return null;

    // owner
    const owner_start = p;
    while (p < line.len and isIdentChar(line[p])) p += 1;
    if (p == owner_start) return null;
    const owner = line[owner_start..p];

    // "/"
    if (p >= line.len or line[p] != '/') return null;
    p += 1;

    // repo
    const repo_start = p;
    while (p < line.len and isIdentChar(line[p])) p += 1;
    if (p == repo_start) return null;
    const repo = line[repo_start..p];

    // "@"
    if (p >= line.len or line[p] != '@') return null;
    p += 1;

    // sha / ref — lowercase hex 40 is pinned; anything else we skip for --list.
    const sha_start = p;
    while (p < line.len and
        line[p] != ' ' and line[p] != '\t' and
        line[p] != '#' and line[p] != '\r' and line[p] != '\n') p += 1;
    const sha = line[sha_start..p];
    if (!isHex40(sha)) return null;

    // Optional "  # vX.Y.Z" — permissive, take the token after '#'.
    var version: []const u8 = "";
    while (p < line.len and (line[p] == ' ' or line[p] == '\t')) p += 1;
    if (p < line.len and line[p] == '#') {
        p += 1;
        while (p < line.len and (line[p] == ' ' or line[p] == '\t')) p += 1;
        const ver_start = p;
        while (p < line.len and
            line[p] != ' ' and line[p] != '\t' and
            line[p] != '\r' and line[p] != '\n') p += 1;
        version = line[ver_start..p];
    }

    return UsesRef{
        .file = try allocator.dupe(u8, file_path),
        .owner = try allocator.dupe(u8, owner),
        .repo = try allocator.dupe(u8, repo),
        .sha = try allocator.dupe(u8, sha),
        .version = try allocator.dupe(u8, version),
    };
}

fn listUsesInFile(
    allocator: std.mem.Allocator,
    io: std.Io,
    root: std.Io.Dir,
    rel_path: []const u8,
    refs: *std.ArrayList(UsesRef),
) !void {
    const contents = try root.readFileAlloc(io, rel_path, allocator, .limited(1 * 1024 * 1024));
    defer allocator.free(contents);

    var it = std.mem.splitScalar(u8, contents, '\n');
    while (it.next()) |line| {
        if (try parseUsesLine(allocator, rel_path, line)) |ref| {
            try refs.append(allocator, ref);
        }
    }
}

fn scanWorkflowsDir(
    allocator: std.mem.Allocator,
    io: std.Io,
    root: std.Io.Dir,
    refs: *std.ArrayList(UsesRef),
) !void {
    var dir = root.openDir(io, ".github/workflows", .{ .iterate = true }) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };
    defer dir.close(io);

    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (entry.kind != .file) continue;
        if (!(std.mem.endsWith(u8, entry.name, ".yml") or std.mem.endsWith(u8, entry.name, ".yaml"))) continue;
        const rel = try std.fmt.allocPrint(allocator, ".github/workflows/{s}", .{entry.name});
        defer allocator.free(rel);
        try listUsesInFile(allocator, io, root, rel, refs);
    }
}

fn scanActionsDir(
    allocator: std.mem.Allocator,
    io: std.Io,
    root: std.Io.Dir,
    refs: *std.ArrayList(UsesRef),
) !void {
    var top = root.openDir(io, ".github/actions", .{ .iterate = true }) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };
    defer top.close(io);

    var walker = try top.walk(allocator);
    defer walker.deinit();

    while (try walker.next(io)) |entry| {
        if (entry.kind != .file) continue;
        if (!(std.mem.eql(u8, entry.basename, "action.yml") or std.mem.eql(u8, entry.basename, "action.yaml"))) continue;
        const rel = try std.fmt.allocPrint(allocator, ".github/actions/{s}", .{entry.path});
        defer allocator.free(rel);
        try listUsesInFile(allocator, io, root, rel, refs);
    }
}

fn refLess(_: void, a: UsesRef, b: UsesRef) bool {
    if (!std.mem.eql(u8, a.file, b.file)) return std.mem.order(u8, a.file, b.file) == .lt;
    if (!std.mem.eql(u8, a.owner, b.owner)) return std.mem.order(u8, a.owner, b.owner) == .lt;
    return std.mem.order(u8, a.repo, b.repo) == .lt;
}

fn trimLeadingWs(s: []const u8) []const u8 {
    var i: usize = 0;
    while (i < s.len and (s[i] == ' ' or s[i] == '\t')) : (i += 1) {}
    return s[i..];
}

fn trimTrailingWs(s: []const u8) []const u8 {
    var end = s.len;
    while (end > 0 and (s[end - 1] == ' ' or s[end - 1] == '\t' or s[end - 1] == '\r')) : (end -= 1) {}
    return s[0..end];
}

/// Matches `enforce_enabled:` with any amount of whitespace, followed by `false`.
/// Used to honour the `.shepherd.yml` → `dependabot.enforce_enabled: false` opt-out.
/// Deliberately permissive (not a full YAML parser): if the user writes it
/// anywhere in the file at zero-or-more leading indent, we treat it as opt-out.
fn lineIsEnforceDisabled(line: []const u8) bool {
    const t = trimLeadingWs(trimTrailingWs(line));
    const key = "enforce_enabled:";
    if (!std.mem.startsWith(u8, t, key)) return false;
    const rest = trimLeadingWs(t[key.len..]);
    return std.mem.eql(u8, rest, "false");
}

fn lineIsVersionTwo(line: []const u8) bool {
    const t = trimLeadingWs(trimTrailingWs(line));
    // Must match exactly `version: 2` (allow spaces after the colon).
    const key = "version:";
    if (!std.mem.startsWith(u8, t, key)) return false;
    const rest = trimLeadingWs(t[key.len..]);
    return std.mem.eql(u8, rest, "2");
}

fn lineIsPackageEcosystem(line: []const u8) bool {
    const t = trimLeadingWs(trimTrailingWs(line));
    // Accept both `- package-ecosystem: NAME` and (less common) `package-ecosystem: NAME`.
    const bare = "package-ecosystem:";
    const bulleted = "- package-ecosystem:";
    return std.mem.startsWith(u8, t, bulleted) or std.mem.startsWith(u8, t, bare);
}

fn cmdVerifyDependabot(allocator: std.mem.Allocator, io: std.Io, opts: Options) !u8 {
    var root = std.Io.Dir.cwd().openDir(io, opts.root, .{}) catch |err| {
        std.debug.print("error: cannot open root '{s}': {s}\n", .{ opts.root, @errorName(err) });
        return 1;
    };
    defer root.close(io);

    // --- Opt-out check via .shepherd.yml -----------------------------------
    if (root.readFileAlloc(io, ".shepherd.yml", allocator, .limited(64 * 1024))) |shepherd_cfg| {
        defer allocator.free(shepherd_cfg);
        var it = std.mem.splitScalar(u8, shepherd_cfg, '\n');
        while (it.next()) |line| {
            if (lineIsEnforceDisabled(line)) {
                std.debug.print("verify-dependabot: opted out via .shepherd.yml (enforce_enabled: false)\n", .{});
                return 0;
            }
        }
    } else |err| switch (err) {
        error.FileNotFound => {}, // no .shepherd.yml — default is enforce_enabled: true
        else => return err,
    }

    // --- Presence check ----------------------------------------------------
    const contents = root.readFileAlloc(io, ".github/dependabot.yml", allocator, .limited(64 * 1024)) catch |err| switch (err) {
        error.FileNotFound => {
            std.debug.print("verify-dependabot: .github/dependabot.yml is missing (exit 3)\n", .{});
            return 3;
        },
        else => {
            std.debug.print("verify-dependabot: cannot read .github/dependabot.yml: {s}\n", .{@errorName(err)});
            return 1;
        },
    };
    defer allocator.free(contents);

    // --- Shape check: version: 2 AND ≥1 package-ecosystem entry -----------
    var has_version_two = false;
    var has_updates_entry = false;
    var it = std.mem.splitScalar(u8, contents, '\n');
    while (it.next()) |line| {
        if (lineIsVersionTwo(line)) has_version_two = true;
        if (lineIsPackageEcosystem(line)) has_updates_entry = true;
    }
    if (!has_version_two or !has_updates_entry) {
        std.debug.print(
            "verify-dependabot: malformed — version_two={} updates_entry={} (exit 4)\n",
            .{ has_version_two, has_updates_entry },
        );
        return 4;
    }

    std.debug.print("verify-dependabot: ok\n", .{});
    return 0;
}

// --- verify-contract (SH-017) ----------------------------------------------
//
// Checks each managed repo's Makefile for the 8 SH-014 contract targets:
//   build, test, test-affected, smoke, release-artifacts,
//   ci-branch, ci-patch, ci-release, ci-nightly
//
// (That's 9 — `build` + `test` are the long-standing hooks from .shepherd.yml;
// the other 7 are SH-014's additions. The CAP description says "eight
// contract targets"; `build` + `test` + 7 tiered/entry-point targets.)
//
// Opt-out: `.shepherd.yml` → `contract: { enforce_enabled: false }`. The
// check is section-aware (so a `dependabot: { enforce_enabled: false }`
// does NOT silently opt out the contract verifier).

const CONTRACT_TARGETS = [_][]const u8{
    "build",
    "test",
    "test-affected",
    "smoke",
    "release-artifacts",
    "ci-branch",
    "ci-patch",
    "ci-release",
    "ci-nightly",
};

/// Count the leading-whitespace cells (space or tab). Used to detect YAML
/// section boundaries (a key at indent 0 ends the previous section).
fn leadingWsLen(line: []const u8) usize {
    var i: usize = 0;
    while (i < line.len and (line[i] == ' ' or line[i] == '\t')) : (i += 1) {}
    return i;
}

/// Honours `.shepherd.yml → contract: { enforce_enabled: false }`. Walks
/// the file, tracks whether we're inside the `contract:` section (indented
/// child of a top-level `contract:` key), returns true if an
/// `enforce_enabled: false` line appears inside it.
fn isContractOptOut(contents: []const u8) bool {
    var it = std.mem.splitScalar(u8, contents, '\n');
    var in_contract: bool = false;
    while (it.next()) |line| {
        const trimmed = trimTrailingWs(line);
        const ws = leadingWsLen(trimmed);
        const bare = trimLeadingWs(trimmed);
        if (bare.len == 0 or bare[0] == '#') continue; // blank or comment
        if (ws == 0) {
            // Top-level key: enters (or leaves) a section.
            in_contract = std.mem.startsWith(u8, bare, "contract:");
            continue;
        }
        if (in_contract) {
            if (std.mem.startsWith(u8, bare, "enforce_enabled:")) {
                const rest = trimLeadingWs(bare["enforce_enabled:".len..]);
                if (std.mem.eql(u8, rest, "false")) return true;
            }
        }
    }
    return false;
}

/// Returns true if the Makefile declares `<target>:` (recipe definition)
/// OR lists it after `.PHONY:` or `.PHONY`. Scan is permissive (not a
/// full Make parser): a line starting with `<target>:` at indent 0 is
/// a recipe; a `.PHONY:` line listing the target counts too.
fn makefileHasTarget(contents: []const u8, target: []const u8) bool {
    var it = std.mem.splitScalar(u8, contents, '\n');
    while (it.next()) |line| {
        const stripped = trimTrailingWs(line);
        // Recipe definition: "<target>:" at the start of a line (no leading
        // whitespace). Accept trailing ":" or ": <deps>...".
        if (std.mem.startsWith(u8, stripped, target)) {
            const rest = stripped[target.len..];
            if (rest.len > 0 and rest[0] == ':') return true;
        }
        // .PHONY declaration: look for target as a whitespace-separated token
        // after `.PHONY:` (possibly spanning multi-line with `\`).
        if (std.mem.indexOf(u8, stripped, ".PHONY:") != null) {
            var tok_it = std.mem.tokenizeAny(u8, stripped, " \t\\");
            while (tok_it.next()) |tok| {
                if (std.mem.eql(u8, tok, target)) return true;
            }
        }
    }
    return false;
}

fn cmdVerifyContract(allocator: std.mem.Allocator, io: std.Io, opts: Options) !u8 {
    var root = std.Io.Dir.cwd().openDir(io, opts.root, .{}) catch |err| {
        std.debug.print("error: cannot open root '{s}': {s}\n", .{ opts.root, @errorName(err) });
        return 1;
    };
    defer root.close(io);

    // --- Opt-out check via .shepherd.yml (contract section) --------------
    if (root.readFileAlloc(io, ".shepherd.yml", allocator, .limited(64 * 1024))) |shepherd_cfg| {
        defer allocator.free(shepherd_cfg);
        if (isContractOptOut(shepherd_cfg)) {
            std.debug.print("verify-contract: opted out via .shepherd.yml (contract.enforce_enabled: false)\n", .{});
            return 0;
        }
    } else |err| switch (err) {
        error.FileNotFound => {}, // no .shepherd.yml — default is enforce_enabled: true
        else => return err,
    }

    // --- Presence check: Makefile ----------------------------------------
    const contents = root.readFileAlloc(io, "Makefile", allocator, .limited(512 * 1024)) catch |err| switch (err) {
        error.FileNotFound => {
            std.debug.print("verify-contract: Makefile is missing (exit 3)\n", .{});
            return 3;
        },
        else => {
            std.debug.print("verify-contract: cannot read Makefile: {s}\n", .{@errorName(err)});
            return 1;
        },
    };
    defer allocator.free(contents);

    // --- Also read mk/ci.mk if the Makefile `include`s it (SH-044) --------
    // Targets defined in the master include count toward contract coverage.
    var combined: []const u8 = contents;
    var owned: ?[]u8 = null;
    defer if (owned) |b| allocator.free(b);
    if (std.mem.indexOf(u8, contents, "include mk/ci.mk") != null) {
        if (root.readFileAlloc(io, "mk/ci.mk", allocator, .limited(256 * 1024))) |mk| {
            defer allocator.free(mk);
            const merged = try allocator.alloc(u8, contents.len + 1 + mk.len);
            @memcpy(merged[0..contents.len], contents);
            merged[contents.len] = '\n';
            @memcpy(merged[contents.len + 1 ..], mk);
            owned = merged;
            combined = merged;
        } else |err| switch (err) {
            error.FileNotFound => {}, // include line present but file missing — fall through; targets will show as missing
            else => return err,
        }
    }

    // --- Target coverage -------------------------------------------------
    var missing_count: usize = 0;
    for (CONTRACT_TARGETS) |t| {
        if (!makefileHasTarget(combined, t)) {
            std.debug.print("verify-contract: missing target `{s}`\n", .{t});
            missing_count += 1;
        }
    }
    if (missing_count > 0) {
        std.debug.print(
            "verify-contract: {d} of {d} SH-014 contract target(s) missing (exit 4)\n",
            .{ missing_count, CONTRACT_TARGETS.len },
        );
        return 4;
    }

    std.debug.print("verify-contract: ok ({d}/{d} contract targets present)\n", .{ CONTRACT_TARGETS.len, CONTRACT_TARGETS.len });
    return 0;
}

// ---------------------------------------------------------------------------
// --verify-prepush (SH-033): verify a pre-push gate is wired on this repo.
// Requires the fast `make hook-push` push tier (SH-042/SH-057) — NOT the heavy
// `make check`. Accepts three forms:
//   (a) .pre-commit-config.yaml containing a hook with `entry: make hook-push`
//       inside a `stages: [pre-push]` block (or a stages wildcard).
//   (b) .husky/pre-push script that invokes `make hook-push`.
//   (c) .githooks/pre-push script that invokes `make hook-push`.
// Exit 3 if no pre-push config exists; exit 4 if present but doesn't call
// `make hook-push`.
// ---------------------------------------------------------------------------

/// Return true if the pre-commit config has a hook whose entry is
/// `make hook-push` AND whose stages list includes `pre-push`. Permissive
/// block-scanning (not a full YAML parser): look for consecutive lines matching
/// the two invariants within the same hook.
fn preCommitHasHookPush(contents: []const u8) bool {
    var it = std.mem.splitScalar(u8, contents, '\n');
    var saw_hook_push_entry = false;
    var saw_pre_push_stage = false;
    while (it.next()) |raw| {
        const line = trimTrailingWs(raw);
        // Reset on a new `- id:` line (next hook).
        const t = trimLeadingWs(line);
        if (std.mem.startsWith(u8, t, "- id:")) {
            if (saw_hook_push_entry and saw_pre_push_stage) return true;
            saw_hook_push_entry = false;
            saw_pre_push_stage = false;
            continue;
        }
        // `entry: ... make hook-push ...` — permissive: accept wrappers like
        // `bash -c 'source .venv/bin/activate && make hook-push'`.
        if (std.mem.startsWith(u8, t, "entry:")) {
            const rest = t[6..];
            if (std.mem.indexOf(u8, rest, "make hook-push") != null) {
                saw_hook_push_entry = true;
            }
        }
        // `stages: [pre-push]` or `stages: [pre-push, ...]`.
        if (std.mem.startsWith(u8, t, "stages:")) {
            const rest = trimLeadingWs(t[7..]);
            if (std.mem.indexOf(u8, rest, "pre-push") != null) {
                saw_pre_push_stage = true;
            }
        }
    }
    return saw_hook_push_entry and saw_pre_push_stage;
}

fn prePushScriptHasHookPush(contents: []const u8) bool {
    // Any line containing `make hook-push` (comments stripped by substring match).
    return std.mem.indexOf(u8, contents, "make hook-push") != null;
}

// --- commit-stage mirror of the pre-push detectors (SH-065) ----------------
fn preCommitHasHookCommit(contents: []const u8) bool {
    var it = std.mem.splitScalar(u8, contents, '\n');
    var saw_hook_commit_entry = false;
    var saw_pre_commit_stage = false;
    while (it.next()) |raw| {
        const t = trimLeadingWs(trimTrailingWs(raw));
        if (std.mem.startsWith(u8, t, "- id:")) {
            if (saw_hook_commit_entry and saw_pre_commit_stage) return true;
            saw_hook_commit_entry = false;
            saw_pre_commit_stage = false;
            continue;
        }
        if (std.mem.startsWith(u8, t, "entry:")) {
            if (std.mem.indexOf(u8, t[6..], "make hook-commit") != null) saw_hook_commit_entry = true;
        }
        if (std.mem.startsWith(u8, t, "stages:")) {
            if (std.mem.indexOf(u8, t["stages:".len..], "pre-commit") != null) saw_pre_commit_stage = true;
        }
    }
    return saw_hook_commit_entry and saw_pre_commit_stage;
}

fn prePushScriptHasHookCommit(contents: []const u8) bool {
    return std.mem.indexOf(u8, contents, "make hook-commit") != null;
}

fn trimComment(s: []const u8) []const u8 {
    if (std.mem.indexOfScalar(u8, s, '#')) |h| return s[0..h];
    return s;
}

/// Extract the RHS value of the `PUSH_STEPS` assignment in a Makefile, or null.
fn makefilePushStepsValue(makefile: []const u8) ?[]const u8 {
    var it = std.mem.splitScalar(u8, makefile, '\n');
    while (it.next()) |raw| {
        const t = trimLeadingWs(trimTrailingWs(raw));
        if (!std.mem.startsWith(u8, t, "PUSH_STEPS")) continue;
        var rest = trimLeadingWs(t["PUSH_STEPS".len..]);
        if (std.mem.startsWith(u8, rest, ":=")) {
            rest = rest[2..];
        } else if (std.mem.startsWith(u8, rest, "?=")) {
            rest = rest[2..];
        } else if (std.mem.startsWith(u8, rest, "+=")) {
            rest = rest[2..];
        } else if (std.mem.startsWith(u8, rest, "=")) {
            rest = rest[1..];
        } else {
            continue; // "PUSH_STEPS" prefix but not an assignment (e.g. PUSH_STEPS_FOO)
        }
        return trimTrailingWs(trimLeadingWs(trimComment(rest)));
    }
    return null;
}

/// Return the raw prerequisite string of a Makefile target (text after
/// `name:` on the matching line), or null if no such target line exists.
/// Matches the target name exactly (so `check-docs:` ≠ `check-docs-foo:`).
fn makefileTargetPrereqs(makefile: []const u8, name: []const u8) ?[]const u8 {
    var it = std.mem.splitScalar(u8, makefile, '\n');
    while (it.next()) |raw| {
        const t = trimLeadingWs(trimTrailingWs(raw));
        if (!std.mem.startsWith(u8, t, name)) continue;
        const after = t[name.len..];
        if (after.len == 0 or after[0] != ':') continue; // not this target
        return trimLeadingWs(trimTrailingWs(trimComment(after[1..])));
    }
    return null;
}

/// Enforce check-docs membership (SH-066 / handoff §4.3): a NON-STUB
/// `check-docs` (one that declares prerequisites) must fire all three
/// fleet-mandatory drift gates — verify-traceability, verify-changelog,
/// verify-index-status. A stub (`check-docs:` with no prerequisites — e.g. a
/// test fixture or a repo that expresses members only in the recipe) is out of
/// scope here and skipped. Returns a violation message, or null.
fn checkDocsMembershipViolation(makefile: []const u8) ?[]const u8 {
    const prereqs = makefileTargetPrereqs(makefile, "check-docs") orelse return null;
    if (prereqs.len == 0) return null; // stub / recipe-only — skip
    const mandatory = [_][]const u8{ "verify-traceability", "verify-changelog", "verify-index-status" };
    for (mandatory) |want| {
        var found = false;
        var it = std.mem.tokenizeAny(u8, prereqs, " \t");
        while (it.next()) |tok| {
            if (std.mem.eql(u8, tok, want)) {
                found = true;
                break;
            }
        }
        if (!found) {
            if (std.mem.eql(u8, want, "verify-traceability"))
                return "check-docs does not fire verify-traceability (SH-066: a non-stub check-docs must run verify-traceability + verify-changelog + verify-index-status)";
            if (std.mem.eql(u8, want, "verify-changelog"))
                return "check-docs does not fire verify-changelog (SH-066: a non-stub check-docs must run verify-traceability + verify-changelog + verify-index-status)";
            return "check-docs does not fire verify-index-status (SH-066: a non-stub check-docs must run verify-traceability + verify-changelog + verify-index-status)";
        }
    }
    return null;
}

fn makefileCommitStepsValue(makefile: []const u8) ?[]const u8 {
    var it = std.mem.splitScalar(u8, makefile, '\n');
    while (it.next()) |raw| {
        const t = trimLeadingWs(trimTrailingWs(raw));
        if (!std.mem.startsWith(u8, t, "COMMIT_STEPS")) continue;
        var rest = trimLeadingWs(t["COMMIT_STEPS".len..]);
        if (std.mem.startsWith(u8, rest, ":=")) {
            rest = rest[2..];
        } else if (std.mem.startsWith(u8, rest, "?=")) {
            rest = rest[2..];
        } else if (std.mem.startsWith(u8, rest, "+=")) {
            rest = rest[2..];
        } else if (std.mem.startsWith(u8, rest, "=")) {
            rest = rest[1..];
        } else {
            continue; // "COMMIT_STEPS" prefix but not an assignment
        }
        return trimTrailingWs(trimLeadingWs(trimComment(rest)));
    }
    return null;
}

/// A COMMIT_STEPS token is off-contract for the thin+fast commit tier (SH-065
/// / handoff §2a) when it is a heavy build/type/test/doc step. Allowed:
/// formatters + linters (*-fmt, *-staged, lint*, prettier-check), the cheap
/// verify-memory-size size guard, and secret-scan-staged. Forbidden: `type`,
/// `test`, any `test-*`, `build`, `check-docs`, `smoke`, `check-smart*`,
/// `ci-*`, and every `verify-*` chain EXCEPT verify-memory-size.
fn commitTokenForbidden(tok: []const u8) bool {
    if (std.mem.eql(u8, tok, "type")) return true;
    if (std.mem.eql(u8, tok, "test")) return true;
    if (std.mem.eql(u8, tok, "build")) return true;
    if (std.mem.eql(u8, tok, "check-docs")) return true;
    if (std.mem.eql(u8, tok, "smoke")) return true;
    if (std.mem.startsWith(u8, tok, "test-")) return true;
    if (std.mem.startsWith(u8, tok, "check-smart")) return true;
    if (std.mem.startsWith(u8, tok, "ci-")) return true;
    if (std.mem.startsWith(u8, tok, "verify-") and !std.mem.eql(u8, tok, "verify-memory-size")) return true;
    return false;
}

/// Validate COMMIT_STEPS against the fleet-canonical thin+fast commit tier:
/// mandatory secret-scan-staged, no heavy tokens. Returns a message or null.
fn commitStepsViolation(makefile: []const u8) ?[]const u8 {
    const val = makefileCommitStepsValue(makefile) orelse
        return "Makefile has no COMMIT_STEPS assignment";
    var saw_secret = false;
    var it = std.mem.tokenizeAny(u8, val, " \t");
    while (it.next()) |tok| {
        if (std.mem.eql(u8, tok, "secret-scan-staged")) {
            saw_secret = true;
        } else if (commitTokenForbidden(tok)) {
            return "COMMIT_STEPS carries an off-contract token (allowed: formatters/linters [lint*, *-fmt, *-staged, prettier-check], verify-memory-size, and mandatory secret-scan-staged; heavy type, test*, build, check-docs, smoke, check-smart*, ci-*, standalone verify-* chains belong in ci-branch or at push)";
        }
    }
    if (!saw_secret)
        return "COMMIT_STEPS must include secret-scan-staged (the mandatory fleet commit-stage secret gate)";
    return null;
}

/// Validate PUSH_STEPS against the fleet-canonical fast push tier
/// (SH-064, amended by the hook-tier-alignment handoff §2b/§4.1):
/// shape `<fast-lint-token> [test-updates] check-docs`. `check-docs` is
/// mandatory for every repo (incl. npm). See pushStepsViolation for the token
/// allowlist. Returns a violation message, or null when OK.
// A "fast-lint" token may occupy the lint slot of the push tier (handoff §2b,
// decision 1 — big repos keep their smart variants, npm uses its `check` alias;
// no forced rename).
fn isFastLintToken(tok: []const u8) bool {
    return std.mem.eql(u8, tok, "lint") or
        std.mem.eql(u8, tok, "lint-updates") or
        std.mem.eql(u8, tok, "lint-staged") or
        std.mem.eql(u8, tok, "check");
}

// Enforces the fleet-canonical push tier shape:
//   <fast-lint-token> [test-updates] check-docs
// `check-docs` is mandatory for EVERY repo (incl. npm) — it carries the
// always-on verify-* gates. A fast-lint token is required. `test-updates` (the
// affected-only test form) is the ONLY test token allowed. Everything else —
// full `test`, `build`, `type`, `check-smart*`, `smoke`, any `ci-*`, and any
// standalone `verify-*` — is off-contract (runs in ci-branch, or reaches push
// only inside check-docs).
fn pushStepsViolation(makefile: []const u8) ?[]const u8 {
    const val = makefilePushStepsValue(makefile) orelse
        return "Makefile has no PUSH_STEPS assignment";
    var saw_check_docs = false;
    var saw_lint_slot = false;
    var it = std.mem.tokenizeAny(u8, val, " \t");
    while (it.next()) |tok| {
        if (std.mem.eql(u8, tok, "check-docs")) {
            saw_check_docs = true;
        } else if (isFastLintToken(tok)) {
            saw_lint_slot = true;
        } else if (std.mem.eql(u8, tok, "test-updates")) {
            // allowed: affected-only test token
        } else {
            return "PUSH_STEPS carries an off-contract token (allowed: one fast-lint token [lint|lint-updates|lint-staged|check], optional test-updates, and mandatory check-docs; full test/build/type/check-smart*/smoke/ci-*/standalone verify-* belong in ci-branch or inside check-docs)";
        }
    }
    if (!saw_check_docs)
        return "PUSH_STEPS must include check-docs (the always-on doc/verify gate — mandatory for every repo, including npm)";
    if (!saw_lint_slot)
        return "PUSH_STEPS must include a fast-lint token (lint|lint-updates|lint-staged|check)";
    return null;
}

fn cmdVerifyPrepush(allocator: std.mem.Allocator, io: std.Io, opts: Options) !u8 {
    var root = std.Io.Dir.cwd().openDir(io, opts.root, .{}) catch |err| {
        std.debug.print("error: cannot open root '{s}': {s}\n", .{ opts.root, @errorName(err) });
        return 1;
    };
    defer root.close(io);

    // --- Opt-out check via .shepherd.yml (dev-cycle section) ------------
    if (root.readFileAlloc(io, ".shepherd.yml", allocator, .limited(64 * 1024))) |cfg| {
        defer allocator.free(cfg);
        var it = std.mem.splitScalar(u8, cfg, '\n');
        var in_dev_cycle = false;
        while (it.next()) |raw| {
            const t = trimLeadingWs(trimTrailingWs(raw));
            if (std.mem.startsWith(u8, t, "dev_cycle:")) {
                in_dev_cycle = true;
                continue;
            }
            // Leaving the block: a non-indented key-like line.
            if (in_dev_cycle and raw.len > 0 and raw[0] != ' ' and raw[0] != '\t') {
                in_dev_cycle = false;
            }
            if (in_dev_cycle and std.mem.startsWith(u8, t, "prepush_enforce:")) {
                const rest = trimLeadingWs(t["prepush_enforce:".len..]);
                if (std.mem.eql(u8, rest, "false")) {
                    std.debug.print("verify-prepush: opted out via .shepherd.yml (dev_cycle.prepush_enforce: false)\n", .{});
                    return 0;
                }
            }
        }
    } else |err| switch (err) {
        error.FileNotFound => {},
        else => return err,
    }

    // --- Step 1: a pre-push config must wire `make hook-push` -----------
    const Wiring = enum { ok, present_bad, none };
    var wiring: Wiring = .none;
    var mechanism: []const u8 = "";

    if (root.readFileAlloc(io, ".pre-commit-config.yaml", allocator, .limited(256 * 1024))) |cfg| {
        defer allocator.free(cfg);
        if (preCommitHasHookPush(cfg)) {
            wiring = .ok;
            mechanism = ".pre-commit-config.yaml";
        } else {
            wiring = .present_bad;
            mechanism = ".pre-commit-config.yaml (no hook with `entry: make hook-push` + `stages: [pre-push]`)";
        }
    } else |err| switch (err) {
        error.FileNotFound => {}, // fall through to husky check
        else => return err,
    }

    if (wiring == .none) {
        if (root.readFileAlloc(io, ".husky/pre-push", allocator, .limited(256 * 1024))) |cfg| {
            defer allocator.free(cfg);
            if (prePushScriptHasHookPush(cfg)) {
                wiring = .ok;
                mechanism = ".husky/pre-push";
            } else {
                wiring = .present_bad;
                mechanism = ".husky/pre-push (doesn't invoke `make hook-push`)";
            }
        } else |err| switch (err) {
            error.FileNotFound => {},
            else => return err,
        }
    }

    // Pattern used by homelab + kernel-test: git config core.hooksPath = .githooks.
    // We cannot read `git config` from a Zig CLI, so we accept the file's presence
    // + content as evidence; the install step must set core.hooksPath separately.
    if (wiring == .none) {
        if (root.readFileAlloc(io, ".githooks/pre-push", allocator, .limited(256 * 1024))) |cfg| {
            defer allocator.free(cfg);
            if (prePushScriptHasHookPush(cfg)) {
                wiring = .ok;
                mechanism = ".githooks/pre-push";
            } else {
                wiring = .present_bad;
                mechanism = ".githooks/pre-push (doesn't invoke `make hook-push`)";
            }
        } else |err| switch (err) {
            error.FileNotFound => {},
            else => return err,
        }
    }

    switch (wiring) {
        .none => {
            std.debug.print("verify-prepush: no pre-push config found (.pre-commit-config.yaml, .husky/pre-push, or .githooks/pre-push) (exit 3)\n", .{});
            return 3;
        },
        .present_bad => {
            std.debug.print("verify-prepush: pre-push wiring present but not on `make hook-push`: {s} (exit 4)\n", .{mechanism});
            return 4;
        },
        .ok => {},
    }

    // --- Step 2: PUSH_STEPS must resolve to the canonical fast tier ------
    const makefile = root.readFileAlloc(io, "Makefile", allocator, .limited(512 * 1024)) catch |err| switch (err) {
        error.FileNotFound => {
            std.debug.print("verify-prepush: {s} wires `make hook-push` but Makefile is missing (exit 3)\n", .{mechanism});
            return 3;
        },
        else => return err,
    };
    defer allocator.free(makefile);

    if (pushStepsViolation(makefile)) |msg| {
        std.debug.print("verify-prepush: {s} wires `make hook-push`, but PUSH_STEPS is off-contract: {s} (exit 4)\n", .{ mechanism, msg });
        return 4;
    }
    if (checkDocsMembershipViolation(makefile)) |msg| {
        std.debug.print("verify-prepush: {s} wires `make hook-push`, but {s} (exit 4)\n", .{ mechanism, msg });
        return 4;
    }

    std.debug.print("verify-prepush: ok ({s} wires `make hook-push`; PUSH_STEPS is the canonical fast tier)\n", .{mechanism});
    return 0;
}

// ---------------------------------------------------------------------------
// --verify-precommit (SH-065): mirror of --verify-prepush for the commit tier.
// A pre-commit mechanism must wire `make hook-commit`, and COMMIT_STEPS must
// resolve to the fleet-canonical thin+fast commit tier (mandatory
// secret-scan-staged; no heavy type/test*/build/check-docs/verify-chain tokens).
// ---------------------------------------------------------------------------
fn cmdVerifyPrecommit(allocator: std.mem.Allocator, io: std.Io, opts: Options) !u8 {
    var root = std.Io.Dir.cwd().openDir(io, opts.root, .{}) catch |err| {
        std.debug.print("error: cannot open root '{s}': {s}\n", .{ opts.root, @errorName(err) });
        return 1;
    };
    defer root.close(io);

    // --- Step 1: a pre-commit mechanism must wire `make hook-commit` ----
    const Wiring = enum { ok, present_bad, none };
    var wiring: Wiring = .none;
    var mechanism: []const u8 = "";

    if (root.readFileAlloc(io, ".pre-commit-config.yaml", allocator, .limited(256 * 1024))) |cfg| {
        defer allocator.free(cfg);
        if (preCommitHasHookCommit(cfg)) {
            wiring = .ok;
            mechanism = ".pre-commit-config.yaml";
        } else {
            wiring = .present_bad;
            mechanism = ".pre-commit-config.yaml (no hook with `entry: make hook-commit` + `stages: [pre-commit]`)";
        }
    } else |err| switch (err) {
        error.FileNotFound => {},
        else => return err,
    }

    if (wiring == .none) {
        if (root.readFileAlloc(io, ".husky/pre-commit", allocator, .limited(256 * 1024))) |cfg| {
            defer allocator.free(cfg);
            if (prePushScriptHasHookCommit(cfg)) {
                wiring = .ok;
                mechanism = ".husky/pre-commit";
            } else {
                wiring = .present_bad;
                mechanism = ".husky/pre-commit (doesn't invoke `make hook-commit`)";
            }
        } else |err| switch (err) {
            error.FileNotFound => {},
            else => return err,
        }
    }

    if (wiring == .none) {
        if (root.readFileAlloc(io, ".githooks/pre-commit", allocator, .limited(256 * 1024))) |cfg| {
            defer allocator.free(cfg);
            if (prePushScriptHasHookCommit(cfg)) {
                wiring = .ok;
                mechanism = ".githooks/pre-commit";
            } else {
                wiring = .present_bad;
                mechanism = ".githooks/pre-commit (doesn't invoke `make hook-commit`)";
            }
        } else |err| switch (err) {
            error.FileNotFound => {},
            else => return err,
        }
    }

    switch (wiring) {
        .none => {
            std.debug.print("verify-precommit: no pre-commit config found (.pre-commit-config.yaml, .husky/pre-commit, or .githooks/pre-commit) (exit 3)\n", .{});
            return 3;
        },
        .present_bad => {
            std.debug.print("verify-precommit: pre-commit wiring present but not on `make hook-commit`: {s} (exit 4)\n", .{mechanism});
            return 4;
        },
        .ok => {},
    }

    // --- Step 2: COMMIT_STEPS must resolve to the canonical thin tier ---
    const makefile = root.readFileAlloc(io, "Makefile", allocator, .limited(512 * 1024)) catch |err| switch (err) {
        error.FileNotFound => {
            std.debug.print("verify-precommit: {s} wires `make hook-commit` but Makefile is missing (exit 3)\n", .{mechanism});
            return 3;
        },
        else => return err,
    };
    defer allocator.free(makefile);

    if (commitStepsViolation(makefile)) |msg| {
        std.debug.print("verify-precommit: {s} wires `make hook-commit`, but COMMIT_STEPS is off-contract: {s} (exit 4)\n", .{ mechanism, msg });
        return 4;
    }

    std.debug.print("verify-precommit: ok ({s} wires `make hook-commit`; COMMIT_STEPS is the canonical thin tier)\n", .{mechanism});
    return 0;
}

// ---------------------------------------------------------------------------
// --verify-secret-scan (SH-059, SH-065, SH-075): prove that the fleet secret gate
// works. The wiring comes first: secret-scan-staged in COMMIT_STEPS, the
// secret-scan-push hook, and an unchanged copy of scripts/secret-scan.sh. Then that
// script's self-test commits a fake secret in a throwaway repo and expects the push
// scan to block it. The old gate passed for months because only its presence was
// checked.
// Exit: 0 blocked, 3 no hook config, 4 wrong wiring or not blocked, 5 not proven.
// ---------------------------------------------------------------------------

/// Shepherd's own copy, compiled in. Only an identical script is ever run.
const secret_scan_script = @embedFile("scripts/secret-scan.sh");

/// The hook's list item in .pre-commit-config.yaml, line by line.
const secret_scan_item = [_][]const u8{
    "- repo: local",
    "hooks:",
    "- id: secret-scan-push",
    "name: secret scan (pushed commits)",
    "language: system",
    "entry: scripts/secret-scan.sh push",
    "pass_filenames: false",
    "always_run: true",
    "stages: [pre-push]",
};

/// True when .pre-commit-config.yaml has that item exactly once, in its only `repos:`
/// list, with nothing added. Without a YAML parser this must be strict: a second key
/// wins over the first, any other key (files, exclude, args, …) could keep the hook from
/// scanning, and the same text inside a string is no hook. Hence plain top-level keys
/// only, the item at the column of the list, and the item ends after its last line.
/// fleet-audit.sh applies the same rule.
fn secretScanHookOk(contents: []const u8) bool {
    var it = std.mem.splitScalar(u8, contents, '\n');
    var keyed = false;
    var in_repos = false;
    var repos_keys: usize = 0;
    var found: usize = 0;
    var ids: usize = 0;
    var list_col: ?usize = null; // column of the "- " in the repos list
    var id_col: usize = 0;
    var next: usize = 0; // how many lines of the item have matched
    while (it.next()) |raw| {
        // YAML also ends a line at these, so they could hide a second key in a comment.
        const text = if (std.mem.endsWith(u8, raw, "\r")) raw[0 .. raw.len - 1] else raw;
        for ([_][]const u8{ "\r", "\u{85}", "\u{2028}", "\u{2029}" }) |br| {
            if (std.mem.indexOf(u8, text, br) != null) return false;
        }
        var line = trimTrailingWs(raw);
        const comment = std.mem.indexOf(u8, line, " #");
        if (comment) |i| line = trimTrailingWs(line[0..i]);
        const t = trimLeadingWs(line);
        if (t.len == 0 or t[0] == '#') continue;
        const col = line.len - t.len;
        if (comment != null and next > 0 and next < secret_scan_item.len) return false;
        const item = std.mem.startsWith(u8, t, "- ");
        if (std.mem.indexOf(u8, t, "secret-scan-push") != null) ids += 1;

        if (next == secret_scan_item.len) { // the line after the item
            if (col > list_col.?) return false;
            found += 1;
            next = 0;
        }
        if (col == 0 and !item) {
            if (next != 0) return false;
            if (std.mem.eql(u8, t, "---")) continue;
            keyed = true;
            var k: usize = 0;
            while (k < t.len and (std.ascii.isAlphabetic(t[k]) or t[k] == '_')) k += 1;
            if (k == 0 or k == t.len or t[k] != ':' or (k + 1 < t.len and t[k + 1] != ' ')) return false;
            in_repos = std.mem.eql(u8, t, "repos:");
            if (std.mem.eql(u8, t[0..k], "repos")) repos_keys += 1;
            continue;
        }
        if (!keyed) return false; // the file must start with a plain key
        if (!in_repos) continue;
        const list = list_col orelse col;
        list_col = list;
        if (col < list or (col == list and !std.mem.startsWith(u8, t, "- repo: "))) return false;
        if (next > 0) {
            const want_col = switch (next) {
                1 => list + 2,
                2 => col,
                else => id_col + 2,
            };
            if (next == 2) {
                if (col != list + 2 and col != list + 4) return false;
                id_col = col;
            }
            if (std.mem.eql(u8, t, secret_scan_item[next]) and col == want_col) {
                next += 1;
            } else if (next > 2) {
                return false;
            } else next = 0; // another local repo
        }
        if (next == 0 and comment == null and col == list and std.mem.eql(u8, t, secret_scan_item[0])) next = 1;
    }
    if (next == secret_scan_item.len) found += 1;
    return found == 1 and ids == 1 and repos_keys == 1;
}

fn cmdVerifySecretScan(allocator: std.mem.Allocator, io: std.Io, opts: Options) !u8 {
    var root = std.Io.Dir.cwd().openDir(io, opts.root, .{}) catch |err| {
        std.debug.print("error: cannot open root '{s}': {s}\n", .{ opts.root, @errorName(err) });
        return 1;
    };
    defer root.close(io);

    const cfg = root.readFileAlloc(io, ".pre-commit-config.yaml", allocator, .limited(256 * 1024)) catch |err| switch (err) {
        error.FileNotFound => {
            std.debug.print("verify-secret-scan: no .pre-commit-config.yaml — the push gate is a pre-commit hook (SH-059) (exit 3)\n", .{});
            return 3;
        },
        else => return err,
    };
    defer allocator.free(cfg);

    var commit_covered = false;
    if (root.readFileAlloc(io, "Makefile", allocator, .limited(512 * 1024))) |mk| {
        defer allocator.free(mk);
        if (makefileCommitStepsValue(mk)) |val| {
            var it = std.mem.tokenizeAny(u8, val, " \t");
            while (it.next()) |tok| {
                if (std.mem.eql(u8, tok, "secret-scan-staged")) commit_covered = true;
            }
        }
    } else |err| switch (err) {
        error.FileNotFound => {},
        else => return err,
    }

    var wired = true;
    if (!commit_covered) {
        std.debug.print("verify-secret-scan: COMMIT_STEPS is missing secret-scan-staged, the commit-stage scan (exit 4)\n", .{});
        wired = false;
    }
    if (!secretScanHookOk(cfg)) {
        std.debug.print("verify-secret-scan: .pre-commit-config.yaml needs the secret-scan-push item exactly as in templates/pre-commit-secret-scan.snippet; the old `gitleaks git --staged` hook never saw the pushed commits (SH-075) (exit 4)\n", .{});
        wired = false;
    }
    if (root.readFileAlloc(io, "scripts/secret-scan.sh", allocator, .limited(256 * 1024))) |script| {
        defer allocator.free(script);
        if (!std.mem.eql(u8, script, secret_scan_script)) {
            std.debug.print("verify-secret-scan: scripts/secret-scan.sh differs from shepherd's copy (exit 4)\n", .{});
            wired = false;
        }
    } else |err| switch (err) {
        error.FileNotFound => {
            std.debug.print("verify-secret-scan: scripts/secret-scan.sh is missing, copy it from shepherd (exit 4)\n", .{});
            wired = false;
        },
        else => return err,
    }
    if (!wired) return 4;

    const script_path = try root.realPathFileAlloc(io, "scripts/secret-scan.sh", allocator);
    defer allocator.free(script_path);
    const result = std.process.run(allocator, io, .{ .argv = &.{ script_path, "self-test" } }) catch |err| switch (err) {
        error.AccessDenied => {
            std.debug.print("verify-secret-scan: scripts/secret-scan.sh is not executable, so the hook cannot run it (exit 4)\n", .{});
            return 4;
        },
        else => {
            std.debug.print("verify-secret-scan: not proven, cannot run the self-test: {s} (exit 5)\n", .{@errorName(err)});
            return 5;
        },
    };
    defer allocator.free(result.stdout);
    defer allocator.free(result.stderr);

    switch (result.term) {
        .exited => |code| switch (code) {
            0 => {
                std.debug.print("verify-secret-scan: ok (staged scan + push gate; fake secret blocked)\n", .{});
                return 0;
            },
            1 => {
                std.debug.print("{s}verify-secret-scan: the fake secret was not blocked (exit 4)\n", .{result.stderr});
                return 4;
            },
            else => {},
        },
        else => {},
    }
    std.debug.print("{s}verify-secret-scan: not proven, the self-test could not run (exit 5)\n", .{result.stderr});
    return 5;
}

// ---------------------------------------------------------------------------
// --verify-sha-pin (SH-030): scan .github/workflows/*.yml + .github/actions/
// for any `uses:` ref whose `@<ref>` is NOT a 40-hex SHA. This is the §12
// supply-chain invariant (CVE-2026-33634 — TeamPCP mutable-tag attack).
// ---------------------------------------------------------------------------

const UnpinnedRef = struct {
    file: []u8,
    line_number: usize,
    owner_repo: []u8,  // "owner/repo"
    ref: []u8,          // the non-40-hex ref (e.g. "v4", "main", "sha-xxxxxxx")

    fn deinit(self: UnpinnedRef, allocator: std.mem.Allocator) void {
        allocator.free(self.file);
        allocator.free(self.owner_repo);
        allocator.free(self.ref);
    }
};

/// Parse a line like `uses: owner/repo@<ref>` and return an UnpinnedRef iff
/// the ref is NOT a 40-hex SHA. Returns null for SHA-pinned refs and non-uses
/// lines.
fn parseUsesLineUnpinned(
    allocator: std.mem.Allocator,
    file_path: []const u8,
    line_number: usize,
    line: []const u8,
) !?UnpinnedRef {
    var p: usize = 0;
    while (p < line.len and (line[p] == ' ' or line[p] == '\t')) p += 1;
    if (p < line.len and line[p] == '-') {
        p += 1;
        while (p < line.len and (line[p] == ' ' or line[p] == '\t')) p += 1;
    }

    const keyword = "uses:";
    if (p + keyword.len > line.len) return null;
    if (!std.mem.eql(u8, line[p .. p + keyword.len], keyword)) return null;
    p += keyword.len;

    var saw_ws = false;
    while (p < line.len and (line[p] == ' ' or line[p] == '\t')) : (p += 1) saw_ws = true;
    if (!saw_ws) return null;

    // Local-repo refs + docker:// refs: exempt.
    if (p < line.len and line[p] == '.') return null;
    if (p + 9 <= line.len and std.mem.eql(u8, line[p .. p + 9], "docker://")) return null;

    const owner_start = p;
    while (p < line.len and isIdentChar(line[p])) p += 1;
    if (p == owner_start) return null;

    if (p >= line.len or line[p] != '/') return null;
    p += 1;

    while (p < line.len and isIdentChar(line[p])) p += 1;

    // Internal sub-path: `owner/repo/path/to/workflow.yml@ref`.
    while (p < line.len and line[p] == '/') {
        p += 1;
        while (p < line.len and isIdentChar(line[p])) p += 1;
    }

    if (p >= line.len or line[p] != '@') return null;
    const owner_repo_end = p;
    p += 1;

    const ref_start = p;
    while (p < line.len and
        line[p] != ' ' and line[p] != '\t' and
        line[p] != '#' and line[p] != '\r' and line[p] != '\n') p += 1;
    const ref = line[ref_start..p];
    if (ref.len == 0) return null;
    if (isHex40(ref)) return null;

    return UnpinnedRef{
        .file = try allocator.dupe(u8, file_path),
        .line_number = line_number,
        .owner_repo = try allocator.dupe(u8, line[owner_start..owner_repo_end]),
        .ref = try allocator.dupe(u8, ref),
    };
}

fn listUnpinnedInFile(
    allocator: std.mem.Allocator,
    io: std.Io,
    root: std.Io.Dir,
    rel_path: []const u8,
    refs: *std.ArrayList(UnpinnedRef),
) !void {
    const contents = try root.readFileAlloc(io, rel_path, allocator, .limited(1 * 1024 * 1024));
    defer allocator.free(contents);

    var it = std.mem.splitScalar(u8, contents, '\n');
    var line_number: usize = 0;
    while (it.next()) |line| {
        line_number += 1;
        if (try parseUsesLineUnpinned(allocator, rel_path, line_number, line)) |ref| {
            try refs.append(allocator, ref);
        }
    }
}

fn scanUnpinnedWorkflowsDir(
    allocator: std.mem.Allocator,
    io: std.Io,
    root: std.Io.Dir,
    refs: *std.ArrayList(UnpinnedRef),
) !void {
    var dir = root.openDir(io, ".github/workflows", .{ .iterate = true }) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };
    defer dir.close(io);

    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (entry.kind != .file) continue;
        const name = entry.name;
        const is_yaml = std.mem.endsWith(u8, name, ".yml") or std.mem.endsWith(u8, name, ".yaml");
        if (!is_yaml) continue;
        const rel = try std.fmt.allocPrint(allocator, ".github/workflows/{s}", .{name});
        defer allocator.free(rel);
        try listUnpinnedInFile(allocator, io, root, rel, refs);
    }
}

fn scanUnpinnedActionsDir(
    allocator: std.mem.Allocator,
    io: std.Io,
    root: std.Io.Dir,
    refs: *std.ArrayList(UnpinnedRef),
) !void {
    var top = root.openDir(io, ".github/actions", .{ .iterate = true }) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };
    defer top.close(io);

    var walker = try top.walk(allocator);
    defer walker.deinit();

    while (try walker.next(io)) |entry| {
        if (entry.kind != .file) continue;
        if (!(std.mem.eql(u8, entry.basename, "action.yml") or std.mem.eql(u8, entry.basename, "action.yaml"))) continue;
        const rel = try std.fmt.allocPrint(allocator, ".github/actions/{s}", .{entry.path});
        defer allocator.free(rel);
        try listUnpinnedInFile(allocator, io, root, rel, refs);
    }
}

fn cmdVerifyShaPin(allocator: std.mem.Allocator, io: std.Io, opts: Options) !u8 {
    var root = std.Io.Dir.cwd().openDir(io, opts.root, .{}) catch |err| {
        std.debug.print("error: cannot open root '{s}': {s}\n", .{ opts.root, @errorName(err) });
        return 1;
    };
    defer root.close(io);

    var refs: std.ArrayList(UnpinnedRef) = .empty;
    defer {
        for (refs.items) |r| r.deinit(allocator);
        refs.deinit(allocator);
    }

    try scanUnpinnedWorkflowsDir(allocator, io, root, &refs);
    try scanUnpinnedActionsDir(allocator, io, root, &refs);

    if (refs.items.len == 0) {
        std.debug.print("verify-sha-pin: ok (all uses: refs are SHA-pinned)\n", .{});
        return 0;
    }

    for (refs.items) |r| {
        std.debug.print(
            "verify-sha-pin: unpinned uses: ref {s}:{d} — {s}@{s}\n",
            .{ r.file, r.line_number, r.owner_repo, r.ref },
        );
    }
    std.debug.print(
        "verify-sha-pin: {d} unpinned uses: ref(s) (exit 4) — supply-chain invariant §12 violated\n",
        .{refs.items.len},
    );
    return 4;
}

// ---------------------------------------------------------------------------
// --verify-timeouts (SH-039): each tier workflow's `jobs.<name>.timeout-minutes`
// must be present and within the tier budget. Tier budgets from SH-014:
//   ci-branch.yml  → ≤ 5  min
//   ci-patch.yml   → ≤ 5  min
//   ci-release.yml → ≤ 15 min
//   ci-nightly.yml → ≤ 120 min (soft cap; unbounded by contract but workflows
//                   should still carry a timeout to prevent zombie runs)
// Missing workflow file: exit 3. Missing timeout-minutes: or over-budget: exit 4.
// Workflows not in the tier set are ignored.
// ---------------------------------------------------------------------------

const TierBudget = struct {
    workflow: []const u8,
    max_minutes: u32,
};

const TIER_BUDGETS = [_]TierBudget{
    .{ .workflow = "ci-branch.yml", .max_minutes = 5 },
    .{ .workflow = "ci-patch.yml", .max_minutes = 5 },
    .{ .workflow = "ci-release.yml", .max_minutes = 15 },
    .{ .workflow = "ci-nightly.yml", .max_minutes = 120 },
};

/// Scan a workflow file for the highest `timeout-minutes:` value present in
/// any job. Returns null if the key is absent. Permissive YAML scan (not a
/// full parser) — matches `    timeout-minutes: <N>` at any indent.
fn readMaxTimeout(contents: []const u8) ?u32 {
    var max: ?u32 = null;
    var it = std.mem.splitScalar(u8, contents, '\n');
    while (it.next()) |raw| {
        const line = trimTrailingWs(raw);
        const t = trimLeadingWs(line);
        const key = "timeout-minutes:";
        if (!std.mem.startsWith(u8, t, key)) continue;
        var rest = trimLeadingWs(t[key.len..]);
        // Strip inline comment.
        if (std.mem.indexOfScalar(u8, rest, '#')) |hash_pos| {
            rest = trimTrailingWs(rest[0..hash_pos]);
        }
        const val = std.fmt.parseInt(u32, rest, 10) catch continue;
        if (max == null or val > max.?) max = val;
    }
    return max;
}

fn cmdVerifyTimeouts(allocator: std.mem.Allocator, io: std.Io, opts: Options) !u8 {
    var root = std.Io.Dir.cwd().openDir(io, opts.root, .{}) catch |err| {
        std.debug.print("error: cannot open root '{s}': {s}\n", .{ opts.root, @errorName(err) });
        return 1;
    };
    defer root.close(io);

    var fail = false;
    var missing = false;

    for (TIER_BUDGETS) |b| {
        const rel = try std.fmt.allocPrint(allocator, ".github/workflows/{s}", .{b.workflow});
        defer allocator.free(rel);

        const contents = root.readFileAlloc(io, rel, allocator, .limited(1 * 1024 * 1024)) catch |err| switch (err) {
            error.FileNotFound => {
                std.debug.print("verify-timeouts: {s} missing (exit 3)\n", .{rel});
                missing = true;
                continue;
            },
            else => return err,
        };
        defer allocator.free(contents);

        const maybe_max = readMaxTimeout(contents);
        if (maybe_max == null) {
            std.debug.print(
                "verify-timeouts: {s} has no `timeout-minutes:` key — budget {d} min unenforced\n",
                .{ rel, b.max_minutes },
            );
            fail = true;
            continue;
        }
        const max = maybe_max.?;
        if (max > b.max_minutes) {
            std.debug.print(
                "verify-timeouts: {s} timeout-minutes={d} > budget {d} min\n",
                .{ rel, max, b.max_minutes },
            );
            fail = true;
            continue;
        }
        std.debug.print(
            "verify-timeouts: ok {s} timeout-minutes={d} (budget {d})\n",
            .{ rel, max, b.max_minutes },
        );
    }

    if (missing) return 3;
    if (fail) return 4;
    return 0;
}

fn cmdList(allocator: std.mem.Allocator, io: std.Io, opts: Options) !u8 {
    if (!std.mem.eql(u8, opts.ecosystem, "gh-actions")) {
        std.debug.print("error: ecosystem '{s}' not supported (only 'gh-actions')\n", .{opts.ecosystem});
        return 2;
    }

    var root = std.Io.Dir.cwd().openDir(io, opts.root, .{}) catch |err| {
        std.debug.print("error: cannot open root '{s}': {s}\n", .{ opts.root, @errorName(err) });
        return 1;
    };
    defer root.close(io);

    var refs: std.ArrayList(UsesRef) = .empty;
    defer {
        for (refs.items) |r| r.deinit(allocator);
        refs.deinit(allocator);
    }

    try scanWorkflowsDir(allocator, io, root, &refs);
    try scanActionsDir(allocator, io, root, &refs);

    std.sort.block(UsesRef, refs.items, {}, refLess);

    var buf: [4096]u8 = undefined;
    const stdout_file = std.Io.File.stdout();
    var stdout_writer = stdout_file.writer(io, &buf);
    const w = &stdout_writer.interface;
    for (refs.items) |r| {
        try w.print("{s}\t{s}/{s}\t{s}\t{s}\n", .{ r.file, r.owner, r.repo, r.sha, r.version });
    }
    try w.flush();
    return 0;
}

pub fn main(init: std.process.Init) !u8 {
    const allocator = init.gpa;
    const io = init.io;

    // Collect argv into an owned slice so parseArgs can be index-based.
    var argv: std.ArrayList([]const u8) = .empty;
    defer argv.deinit(allocator);
    var it = init.minimal.args.iterate();
    while (it.next()) |a| try argv.append(allocator, a);

    const opts = parseArgs(argv.items) catch {
        printUsage();
        return 2;
    };

    return switch (opts.mode) {
        .help => blk: {
            printUsage();
            break :blk 0;
        },
        .list => try cmdList(allocator, io, opts),
        .verify_dependabot => try cmdVerifyDependabot(allocator, io, opts),
        .verify_contract => try cmdVerifyContract(allocator, io, opts),
        .verify_sha_pin => try cmdVerifyShaPin(allocator, io, opts),
        .verify_prepush => try cmdVerifyPrepush(allocator, io, opts),
        .verify_precommit => try cmdVerifyPrecommit(allocator, io, opts),
        .verify_timeouts => try cmdVerifyTimeouts(allocator, io, opts),
        .verify_secret_scan => try cmdVerifySecretScan(allocator, io, opts),
        .check, .pr => blk: {
            std.debug.print("error: --{s} not yet implemented (SH-001 follow-up)\n", .{@tagName(opts.mode)});
            break :blk 2;
        },
    };
}
