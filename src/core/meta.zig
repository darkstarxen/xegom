const std = @import("std");

const Type = std.lang.Type;

const print = std.fmt.comptimePrint;

pub const InjectOptions = struct {
    type: type,
    name: []const u8,
    layout: Type.ContainerLayout,
    extras: union(enum) {
        @"union": struct { arg_type: ?type, attrs: Type.Union.FieldAttributes },
        @"struct": struct { backing_int: ?type, attrs: Type.Struct.FieldAttributes },
    },
};
pub fn Inject(comptime T: type, comptime options: InjectOptions) type {
    return switch (options.extras) {
        .@"union" => |extras| Union: {
            const info = switch (@typeInfo(T)) {
                .@"union" => |info| info,
                else => @compileError(print("[Union Field Injection Failed] '{}' is not an union.", .{T})),
            };
            if (@hasField(T, options.name)) @compileError(print(
                "[Union Field Injection Failed] '{}' already has field '{s}'",
                .{ T, options.name },
            ));

            const last_field = info.field_names.len;
            const field_count = info.field_names.len + 1;

            var field_types: [field_count]type = undefined;
            var field_names: [field_count][]const u8 = undefined;
            var field_attrs: [field_count]Type.Union.FieldAttributes = undefined;

            field_names[last_field] = options.name;
            field_types[last_field] = options.type;
            field_attrs[last_field] = extras.attrs;

            @memcpy(field_names[0..info.field_names.len], info.field_names);
            @memcpy(field_types[0..info.field_types.len], info.field_types);
            @memcpy(field_attrs[0..info.field_attrs.len], info.field_attrs);

            break :Union @Union(
                options.layout,
                extras.arg_type,
                &field_names,
                &field_types,
                &field_attrs,
            );
        },
        .@"struct" => |extras| Struct: {
            const info = switch (@typeInfo(T)) {
                .@"struct" => |info| info,
                else => @compileError(print("[Struct Field Injection Failed] '{}' is not a struct.", .{T})),
            };
            if (@hasField(T, options.name)) @compileError(print(
                "[Struct Field Injection Failed] '{}' already has field '{s}'",
                .{ T, options.name },
            ));

            const last_field = info.field_names.len;
            const field_count = info.field_names.len + 1;

            var field_types: [field_count]type = undefined;
            var field_names: [field_count][]const u8 = undefined;
            var field_attrs: [field_count]Type.Struct.FieldAttributes = undefined;

            field_names[last_field] = options.name;
            field_types[last_field] = options.type;
            field_attrs[last_field] = extras.attrs;

            @memcpy(field_names[0..info.field_names.len], info.field_names);
            @memcpy(field_types[0..info.field_types.len], info.field_types);
            @memcpy(field_attrs[0..info.field_attrs.len], info.field_attrs);

            break :Struct @Struct(
                options.layout,
                extras.backing_int,
                &field_names,
                &field_types,
                &field_attrs,
            );
        },
    };
}

pub const MergeOptions = struct {
    backer: union(enum) {
        /// Specifies `T_0` and `T_1` to be unions
        arg_type: ?type,
        /// Specifies `T_0` and `T_1` to be structs
        backing_int: ?type,
    },
    layout: Type.ContainerLayout,
};
pub fn Merge(comptime T_0: type, comptime T_1: type, comptime options: MergeOptions) type {
    return switch (options.backer) {
        .arg_type => |arg_type| Union: {
            const info_0 = switch (@typeInfo(T_0)) {
                .@"union" => |info| info,
                else => @compileError(print("[Union Merge Failed] '{}' is not an union.", .{T_0})),
            };
            const info_1 = switch (@typeInfo(T_1)) {
                .@"union" => |info| info,
                else => @compileError(print("[Union Merge Failed] '{}' is not an union.", .{T_1})),
            };
            const field_count = info_0.field_names.len + info_1.field_names.len;

            {
                var intersection = getPresentFieldName(T_0, info_1.field_names);
                if (intersection.len == 0) intersection = getPresentFieldName(T_1, info_0.field_names);
                if (intersection.len > 0) @compileError(print(
                    "[Union Merge Failed] '{}' and '{}' has common field '{s}'.",
                    .{ T_0, T_1, intersection },
                ));
            }

            var field_types: [field_count]type = undefined;
            var field_names: [field_count][]const u8 = undefined;
            var field_attrs: [field_count]Type.Union.FieldAttributes = undefined;

            @memcpy(field_names[info_0.field_names.len..], info_1.field_names);
            @memcpy(field_names[0..info_0.field_names.len], info_0.field_names);

            @memcpy(field_types[info_0.field_types.len..], info_1.field_types);
            @memcpy(field_types[0..info_0.field_types.len], info_0.field_types);

            @memcpy(field_attrs[info_0.field_attrs.len..], info_1.field_attrs);
            @memcpy(field_attrs[0..info_0.field_attrs.len], info_0.field_attrs);

            break :Union @Union(
                options.layout,
                arg_type,
                &field_names,
                &field_types,
                &field_attrs,
            );
        },
        .backing_int => |backing_int| Struct: {
            const info_0 = switch (@typeInfo(T_0)) {
                .@"struct" => |info| info,
                else => @compileError(print("[Struct Merge Failed] '{}' is not a struct.", .{T_0})),
            };
            const info_1 = switch (@typeInfo(T_1)) {
                .@"struct" => |info| info,
                else => @compileError(print("[Struct Merge Failed] '{}' is not a struct.", .{T_1})),
            };
            const field_count = info_0.field_names.len + info_1.field_names.len;

            {
                var intersection = getPresentFieldName(T_0, info_1.field_names);
                if (intersection.len == 0) intersection = getPresentFieldName(T_1, info_0.field_names);
                if (intersection.len > 0) @compileError(print(
                    "[Struct Merge Failed] '{}' and '{}' has common field '{s}'.",
                    .{ T_0, T_1, intersection },
                ));
            }

            var field_types: [field_count]type = undefined;
            var field_names: [field_count][]const u8 = undefined;
            var field_attrs: [field_count]Type.Struct.FieldAttributes = undefined;

            @memcpy(field_names[info_0.field_names.len..], info_1.field_names);
            @memcpy(field_names[0..info_0.field_names.len], info_0.field_names);

            @memcpy(field_types[info_0.field_types.len..], info_1.field_types);
            @memcpy(field_types[0..info_0.field_types.len], info_0.field_types);

            @memcpy(field_attrs[info_0.field_attrs.len..], info_1.field_attrs);
            @memcpy(field_attrs[0..info_0.field_attrs.len], info_0.field_attrs);

            break :Struct @Struct(
                options.layout,
                backing_int,
                &field_names,
                &field_types,
                &field_attrs,
            );
        },
    };
}

pub fn getPresentFieldName(comptime T: type, comptime field_names: []const []const u8) []const u8 {
    return for (field_names) |field_name| {
        if (@hasField(T, field_name)) break field_name;
    } else &.{};
}
