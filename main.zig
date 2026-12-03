
const std = @import("std");

const Allocator = std.mem.Allocator;
const Io = std.Io;

const VERSION = "1.0.0";

const Format = enum {
    base64,
    base64url,
    hex,
    binary,
    url,
    base32,
};

const Mode = enum {
    encode,
    decode,
};

const usage =
    \\Z64Decoder 1.0.0
    \\
    \\Usage: z64d INPUT FORMAT MODE
    \\
    \\Formats:
    \\  -base64,    -b64
    \\  -base64url, -b64u
    \\  -hex
    \\  -binary,    -bin
    \\  -url
    \\  -base32,    -b32
    \\
    \\Modes:
    \\  --encode, -e
    \\  --decode, -d
    \\
    \\Other:
    \\  --help, -h
    \\  --version, -V
    \\
    \\Examples:
    \\  z64d "Yuun" -base64 --encode
    \\  z64d "WXV1bg==" -base64 --decode
    \\  z64d "Yuun" -hex --encode
    \\
;

fn writeStdout(io: Io, data: []const u8) !void {
    try Io.File.stdout().writeStreamingAll(io, data);
}

fn writeStderr(io: Io, data: []const u8) void {
    Io.File.stderr().writeStreamingAll(io, data) catch {};
}

fn fail(io: Io, message: []const u8) void {
    writeStderr(io, "z64d: ");
    writeStderr(io, message);
    writeStderr(io, "\n");
}

fn hexValue(c: u8) ?u8 {
    return switch (c) {
        '0'...'9' => c - '0',
        'a'...'f' => c - 'a' + 10,
        'A'...'F' => c - 'A' + 10,
        else => null,
    };
}

fn checkedMul(a: usize, b: usize) !usize {
    return std.math.mul(usize, a, b) catch error.InputTooLarge;
}

fn checkedAdd(a: usize, b: usize) !usize {
    return std.math.add(usize, a, b) catch error.InputTooLarge;
}

// BASE64

const b64_standard = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
const b64_url = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";

fn b64Value(c: u8, url_safe: bool) ?u8 {
    return switch (c) {
        'A'...'Z' => c - 'A',
        'a'...'z' => c - 'a' + 26,
        '0'...'9' => c - '0' + 52,
        '+' => if (!url_safe) 62 else null,
        '/' => if (!url_safe) 63 else null,
        '-' => if (url_safe) 62 else null,
        '_' => if (url_safe) 63 else null,
        else => null,
    };
}

fn base64Encode(a: Allocator, input: []const u8, url_safe: bool) ![]u8 {
    const alphabet = if (url_safe) b64_url else b64_standard;

    const groups = try checkedAdd(input.len, 2);
    const out_len = try checkedMul(groups / 3, 4);

    const out = try a.alloc(u8, out_len);
    errdefer a.free(out);

    var i: usize = 0;
    var j: usize = 0;

    while (i + 3 <= input.len) : (i += 3) {
        const n =
            (@as(u32, input[i]) << 16) |
            (@as(u32, input[i + 1]) << 8) |
            @as(u32, input[i + 2]);

        out[j] = alphabet[(n >> 18) & 63];
        out[j + 1] = alphabet[(n >> 12) & 63];
        out[j + 2] = alphabet[(n >> 6) & 63];
        out[j + 3] = alphabet[n & 63];

        j += 4;
    }

    const rem = input.len - i;

    if (rem == 1) {
        const n = @as(u32, input[i]) << 16;

        out[j] = alphabet[(n >> 18) & 63];
        out[j + 1] = alphabet[(n >> 12) & 63];
        out[j + 2] = '=';
        out[j + 3] = '=';
    } else if (rem == 2) {
        const n =
            (@as(u32, input[i]) << 16) |
            (@as(u32, input[i + 1]) << 8);

        out[j] = alphabet[(n >> 18) & 63];
        out[j + 1] = alphabet[(n >> 12) & 63];
        out[j + 2] = alphabet[(n >> 6) & 63];
        out[j + 3] = '=';
    }

    return out;
}

fn base64Decode(a: Allocator, input: []const u8, url_safe: bool) ![]u8 {
    if (input.len % 4 != 0) return error.InvalidBase64Length;

    var padding: usize = 0;

    if (input.len > 0 and input[input.len - 1] == '=') padding += 1;
    if (input.len > 1 and input[input.len - 2] == '=') padding += 1;

    const groups = input.len / 4;
    const decoded_len = try checkedMul(groups, 3);
    const out_len = decoded_len - padding;

    const out = try a.alloc(u8, out_len);
    errdefer a.free(out);

    var i: usize = 0;
    var j: usize = 0;

    while (i < input.len) : (i += 4) {
        const last = i + 4 == input.len;

        const c0 = input[i];
        const c1 = input[i + 1];
        const c2 = input[i + 2];
        const c3 = input[i + 3];

        if (c0 == '=' or c1 == '=') return error.InvalidBase64Padding;
        const v0 = b64Value(c0, url_safe) orelse return error.InvalidBase64Character;
        const v1 = b64Value(c1, url_safe) orelse return error.InvalidBase64Character;

        const v2: u8 = if (c2 == '=' and last) 0 else
            b64Value(c2, url_safe) orelse return error.InvalidBase64Character;

        const v3: u8 = if (c3 == '=' and last) 0 else
            b64Value(c3, url_safe) orelse return error.InvalidBase64Character;

        if (c2 == '=' and (!last or c3 != '=')) return error.InvalidBase64Padding;
        if (c3 == '=' and !last) return error.InvalidBase64Padding;
        if (c2 == '=' and padding != 2) return error.InvalidBase64Padding;
        if (c3 == '=' and padding == 0) return error.InvalidBase64Padding;

        if (c2 == '=' and (v1 & 15) != 0) return error.InvalidBase64Padding;
        if (c3 == '=' and c2 != '=' and (v2 & 3) != 0) return error.InvalidBase64Padding;

        const n =
            (@as(u32, v0) << 18) |
            (@as(u32, v1) << 12) |
            (@as(u32, v2) << 6) |
            @as(u32, v3);

        if (j < out_len) {
            out[j] = @truncate(n >> 16);
            j += 1;
        }

        if (j < out_len) {
            out[j] = @truncate(n >> 8);
            j += 1;
        }

        if (j < out_len) {
            out[j] = @truncate(n);
            j += 1;
        }
    }

    return out;
}

// HEX

fn hexEncode(a: Allocator, input: []const u8) ![]u8 {
    const alphabet = "0123456789abcdef";
    const len = try checkedMul(input.len, 2);

    const out = try a.alloc(u8, len);

    for (input, 0..) |byte, i| {
        out[i * 2] = alphabet[byte >> 4];
        out[i * 2 + 1] = alphabet[byte & 15];
    }

    return out;
}

fn hexDecode(a: Allocator, input: []const u8) ![]u8 {
    if (input.len % 2 != 0) return error.InvalidHexLength;

    const out = try a.alloc(u8, input.len / 2);

    for (0..out.len) |i| {
        const hi = hexValue(input[i * 2]) orelse return error.InvalidHexCharacter;
        const lo = hexValue(input[i * 2 + 1]) orelse return error.InvalidHexCharacter;

        out[i] = (hi << 4) | lo;
    }

    return out;
}

// BINARY

fn binaryEncode(a: Allocator, input: []const u8) ![]u8 {
    const len = try checkedMul(input.len, 8);
    const out = try a.alloc(u8, len);

    for (input, 0..) |byte, i| {
        for (0..8) |bit| {
            out[i * 8 + bit] =
                if ((byte & (@as(u8, 0x80) >> @intCast(bit))) != 0) '1' else '0';
        }
    }

    return out;
}

fn binaryDecode(a: Allocator, input: []const u8) ![]u8 {
    if (input.len % 8 != 0) return error.InvalidBinaryLength;

    const out = try a.alloc(u8, input.len / 8);

    for (0..out.len) |i| {
        var byte: u8 = 0;

        for (0..8) |bit| {
            const c = input[i * 8 + bit];

            if (c != '0' and c != '1') return error.InvalidBinaryCharacter;

            byte = (byte << 1) | (c - '0');
        }

        out[i] = byte;
    }

    return out;
}

// URL

fn isUnreserved(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or
        c == '-' or c == '_' or c == '.' or c == '~';
}

fn urlEncode(a: Allocator, input: []const u8) ![]u8 {
    const alphabet = "0123456789ABCDEF";

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(a);

    for (input) |c| {
        if (isUnreserved(c)) {
            try out.append(a, c);
        } else {
            try out.append(a, '%');
            try out.append(a, alphabet[c >> 4]);
            try out.append(a, alphabet[c & 15]);
        }
    }

    return out.toOwnedSlice(a);
}

fn urlDecode(a: Allocator, input: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(a);

    var i: usize = 0;

    while (i < input.len) {
        if (input[i] == '%') {
            if (input.len - i < 3) return error.InvalidUrlEscape;

            const hi = hexValue(input[i + 1]) orelse return error.InvalidUrlEscape;
            const lo = hexValue(input[i + 2]) orelse return error.InvalidUrlEscape;

            try out.append(a, (hi << 4) | lo);
            i += 3;
        } else {
            try out.append(a, input[i]);
            i += 1;
        }
    }

    return out.toOwnedSlice(a);
}

// BASE32

const b32_alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";

fn base32Encode(a: Allocator, input: []const u8) ![]u8 {
    const padded_len = try checkedAdd(input.len, 4);
    const groups = padded_len / 5;
    const out_len = try checkedMul(groups, 8);

    const out = try a.alloc(u8, out_len);
    errdefer a.free(out);

    var buffer: u64 = 0;
    var bits: u6 = 0;
    var j: usize = 0;

    for (input) |byte| {
        buffer = (buffer << 8) | byte;
        bits += 8;

        while (bits >= 5) {
            bits -= 5;
            out[j] = b32_alphabet[(buffer >> bits) & 31];
            j += 1;
        }
    }

    if (bits > 0) {
        out[j] = b32_alphabet[(buffer << (5 - bits)) & 31];
        j += 1;
    }

    while (j < out_len) : (j += 1) {
        out[j] = '=';
    }

    return out;
}

fn base32Value(c: u8) ?u8 {
    return switch (c) {
        'A'...'Z' => c - 'A',
        'a'...'z' => c - 'a',
        '2'...'7' => c - '2' + 26,
        else => null,
    };
}

fn base32Decode(a: Allocator, input: []const u8) ![]u8 {
    if (input.len % 8 != 0) return error.InvalidBase32Length;

    var padding: usize = 0;
    var end = input.len;

    while (end > 0 and input[end - 1] == '=') : (end -= 1) {
        padding += 1;
    }

    if (padding > 6) return error.InvalidBase32Padding;

    const remainder = end % 8;

    if (remainder != 0 and remainder != 2 and remainder != 4 and remainder != 5 and remainder != 7) {
        return error.InvalidBase32Length;
    }

    const expected_padding: usize = switch (remainder) {
        0 => 0,
        2 => 6,
        4 => 4,
        5 => 3,
        7 => 1,
        else => unreachable,
    };

    if (padding != expected_padding) return error.InvalidBase32Padding;

    const out_len = (end * 5) / 8;
    const out = try a.alloc(u8, out_len);
    errdefer a.free(out);

    var buffer: u64 = 0;
    var bits: u6 = 0;
    var j: usize = 0;

    for (input[0..end]) |c| {
        const value = base32Value(c) orelse return error.InvalidBase32Character;

        buffer = (buffer << 5) | value;
        bits += 5;

        if (bits >= 8) {
            bits -= 8;

            if (j < out.len) {
                out[j] = @truncate(buffer >> bits);
                j += 1;
            }
        }
    }

    if (bits > 0 and (buffer & ((@as(u64, 1) << bits) - 1)) != 0) {
        return error.InvalidBase32Padding;
    }

    return out;
}

// DISPATCH

fn transform(a: Allocator, format: Format, mode: Mode, input: []const u8) ![]u8 {
    return switch (format) {
        .base64 => if (mode == .encode)
            try base64Encode(a, input, false)
        else
            try base64Decode(a, input, false),

        .base64url => if (mode == .encode)
            try base64Encode(a, input, true)
        else
            try base64Decode(a, input, true),

        .hex => if (mode == .encode)
            try hexEncode(a, input)
        else
            try hexDecode(a, input),

        .binary => if (mode == .encode)
            try binaryEncode(a, input)
        else
            try binaryDecode(a, input),

        .url => if (mode == .encode)
            try urlEncode(a, input)
        else
            try urlDecode(a, input),

        .base32 => if (mode == .encode)
            try base32Encode(a, input)
        else
            try base32Decode(a, input),
    };
}

// TESTS

test "hex roundtrip" {
    const a = std.testing.allocator;
    const encoded = try hexEncode(a, "Yuun");
    defer a.free(encoded);

    try std.testing.expectEqualStrings("5975756e", encoded);

    const decoded = try hexDecode(a, encoded);
    defer a.free(decoded);

    try std.testing.expectEqualStrings("Yuun", decoded);
}

test "base64 roundtrip" {
    const a = std.testing.allocator;
    const encoded = try base64Encode(a, "Yuun", false);
    defer a.free(encoded);

    try std.testing.expectEqualStrings("WXV1bg==", encoded);

    const decoded = try base64Decode(a, encoded, false);
    defer a.free(decoded);

    try std.testing.expectEqualStrings("Yuun", decoded);
}

test "binary roundtrip" {
    const a = std.testing.allocator;
    const encoded = try binaryEncode(a, "A");
    defer a.free(encoded);

    try std.testing.expectEqualStrings("01000001", encoded);

    const decoded = try binaryDecode(a, encoded);
    defer a.free(decoded);

    try std.testing.expectEqualStrings("A", decoded);
}

test "base32 roundtrip" {
    const a = std.testing.allocator;
    const encoded = try base32Encode(a, "Yuun");
    defer a.free(encoded);

    const decoded = try base32Decode(a, encoded);
    defer a.free(decoded);

    try std.testing.expectEqualStrings("Yuun", decoded);
}

test "invalid hex" {
    const a = std.testing.allocator;
    const result = hexDecode(a, "xyz");
    try std.testing.expectError(error.InvalidHexLength, result);
}

test "invalid base64 padding" {
    const a = std.testing.allocator;
    const result = base64Decode(a, "AAAA====", false);
    try std.testing.expectError(error.InvalidBase64Padding, result);
}

// MAIN

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const io = init.io;

    const args = try init.minimal.args.toSlice(a);

    if (args.len < 2) {
        fail(io, "missing input");
        writeStderr(io, usage);
        return error.InvalidArguments;
    }

    const input = args[1];

    var format: ?Format = null;
    var mode: ?Mode = null;

    var i: usize = 2;

    while (i < args.len) : (i += 1) {
        const arg = args[i];

        if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
            try writeStdout(io, usage);
            return;
        }

        if (std.mem.eql(u8, arg, "--version") or std.mem.eql(u8, arg, "-V")) {
            try writeStdout(io, "z64d " ++ VERSION ++ "\n");
            return;
        }

        if (std.mem.eql(u8, arg, "--encode") or std.mem.eql(u8, arg, "-e")) {
            if (mode != null) return error.DuplicateMode;
            mode = .encode;
            continue;
        }

        if (std.mem.eql(u8, arg, "--decode") or std.mem.eql(u8, arg, "-d")) {
            if (mode != null) return error.DuplicateMode;
            mode = .decode;
            continue;
        }

        const selected: ?Format = if (std.mem.eql(u8, arg, "-base64") or std.mem.eql(u8, arg, "-b64"))
            .base64
        else if (std.mem.eql(u8, arg, "-base64url") or std.mem.eql(u8, arg, "-b64u"))
            .base64url
        else if (std.mem.eql(u8, arg, "-hex"))
            .hex
        else if (std.mem.eql(u8, arg, "-binary") or std.mem.eql(u8, arg, "-bin"))
            .binary
        else if (std.mem.eql(u8, arg, "-url"))
            .url
        else if (std.mem.eql(u8, arg, "-base32") or std.mem.eql(u8, arg, "-b32"))
            .base32
        else
            null;

        if (selected) |f| {
            if (format != null) return error.DuplicateFormat;
            format = f;
        } else {
            fail(io, "unknown option");
            return error.InvalidArguments;
        }
    }

    const selected_format = format orelse {
        fail(io, "missing format");
        return error.MissingFormat;
    };

    const selected_mode = mode orelse {
        fail(io, "missing mode");
        return error.MissingMode;
    };

    const result = transform(a, selected_format, selected_mode, input) catch |err| {
        fail(io, @errorName(err));
        return err;
    };

    try writeStdout(io, result);
    try writeStdout(io, "\n");
}
