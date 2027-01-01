const std = @import("std");

const Type = std.lang.Type;

const expect = std.testing.expect;
const print = std.fmt.comptimePrint;

pub const InjectOptions = struct {
    type: type,
    name: []const u8,
    layout: Type.ContainerLayout,
    args: union(enum) {
        @"union": struct {
            arg_type: ?type = null,
            attrs: Type.Union.FieldAttributes = .{},
        },
        @"struct": struct {
            backing_int: ?type = null,
            attrs: Type.Struct.FieldAttributes = .{},
        },
    },
};
pub fn Inject(comptime T: type, comptime options: InjectOptions) type {
    return switch (options.args) {
        .@"union" => |args| Union: {
            const info = switch (@typeInfo(T)) {
                .@"union" => |info| info,
                else => @compileError(print("'{}' is not an union.", .{T})),
            };
            if (@hasField(T, options.name))
                @compileError(print("'{}' already has field '{s}'", .{ T, options.name }));

            const last_field = info.field_names.len;
            const field_count = info.field_names.len + 1;

            var field_types: [field_count]type = undefined;
            var field_names: [field_count][]const u8 = undefined;
            var field_attrs: [field_count]Type.Union.FieldAttributes = undefined;

            field_names[last_field] = options.name;
            field_types[last_field] = options.type;
            field_attrs[last_field] = args.attrs;

            @memcpy(field_names[0..info.field_names.len], info.field_names);
            @memcpy(field_types[0..info.field_types.len], info.field_types);
            @memcpy(field_attrs[0..info.field_attrs.len], info.field_attrs);

            break :Union @Union(
                options.layout,
                args.arg_type,
                &field_names,
                &field_types,
                &field_attrs,
            );
        },
        .@"struct" => |args| Struct: {
            const info = switch (@typeInfo(T)) {
                .@"struct" => |info| info,
                else => @compileError(print("'{}' is not a struct.", .{T})),
            };
            if (@hasField(T, options.name))
                @compileError(print("'{}' already has field '{s}'", .{ T, options.name }));

            const last_field = info.field_names.len;
            const field_count = info.field_names.len + 1;

            var field_types: [field_count]type = undefined;
            var field_names: [field_count][]const u8 = undefined;
            var field_attrs: [field_count]Type.Struct.FieldAttributes = undefined;

            field_names[last_field] = options.name;
            field_types[last_field] = options.type;
            field_attrs[last_field] = args.attrs;

            @memcpy(field_names[0..info.field_names.len], info.field_names);
            @memcpy(field_types[0..info.field_types.len], info.field_types);
            @memcpy(field_attrs[0..info.field_attrs.len], info.field_attrs);

            break :Struct @Struct(
                options.layout,
                args.backing_int,
                &field_names,
                &field_types,
                &field_attrs,
            );
        },
    };
}

test Inject {
    {
        const Foo = struct { a: u32 };
        const options = InjectOptions{
            .type = u64,
            .name = "b",
            .layout = .auto,
            .args = .{ .@"struct" = .{} },
        };

        const FooInjected = Inject(Foo, options);
        try expect(@typeInfo(FooInjected) == .@"struct");
        try expect(@hasField(FooInjected, options.name));
        try expect(@FieldType(FooInjected, options.name) == options.type);

        const info = @typeInfo(Foo).@"struct";
        inline for (info.field_names, info.field_types) |name, F| {
            try expect(@hasField(FooInjected, name));
            try expect(@FieldType(FooInjected, name) == F);
        }
    }

    const Foo = union { a: u32 };
    const options = InjectOptions{
        .type = u64,
        .name = "b",
        .layout = .auto,
        .args = .{ .@"union" = .{} },
    };

    const FooInjected = Inject(Foo, options);
    try expect(@typeInfo(FooInjected) == .@"union");
    try expect(@hasField(FooInjected, options.name));
    try expect(@FieldType(FooInjected, options.name) == options.type);

    const info = @typeInfo(Foo).@"union";
    inline for (info.field_names, info.field_types) |name, F| {
        try expect(@hasField(FooInjected, name));
        try expect(@FieldType(FooInjected, name) == F);
    }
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
                else => @compileError(print("'{}' is not an union.", .{T_0})),
            };
            const info_1 = switch (@typeInfo(T_1)) {
                .@"union" => |info| info,
                else => @compileError(print("'{}' is not an union.", .{T_1})),
            };
            const field_count = info_0.field_names.len + info_1.field_names.len;

            {
                var intersection = getFirstPresentFieldName(T_0, info_1.field_names);
                if (intersection.len == 0) intersection = getFirstPresentFieldName(T_1, info_0.field_names);
                if (intersection.len > 0)
                    @compileError(print("'{}' and '{}' has common field '{s}'.", .{ T_0, T_1, intersection }));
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
                else => @compileError(print("'{}' is not a struct.", .{T_0})),
            };
            const info_1 = switch (@typeInfo(T_1)) {
                .@"struct" => |info| info,
                else => @compileError(print("'{}' is not a struct.", .{T_1})),
            };
            const field_count = info_0.field_names.len + info_1.field_names.len;

            {
                var intersection = getFirstPresentFieldName(T_0, info_1.field_names);
                if (intersection.len == 0) intersection = getFirstPresentFieldName(T_1, info_0.field_names);
                if (intersection.len > 0)
                    @compileError(print("'{}' and '{}' has common field '{s}'.", .{ T_0, T_1, intersection }));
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

test Merge {
    {
        const Foo = struct { a: u32 };
        const Bar = struct { b: u64 };

        const FooBar = Merge(Foo, Bar, .{
            .layout = .auto,
            .backer = .{ .backing_int = null },
        });
        try expect(@typeInfo(FooBar) == .@"struct");

        const info_0 = @typeInfo(Foo).@"struct";
        inline for (info_0.field_names, info_0.field_types) |name, F| {
            try expect(@hasField(FooBar, name));
            try expect(@FieldType(FooBar, name) == F);
        }

        const info_1 = @typeInfo(Foo).@"struct";
        inline for (info_1.field_names, info_1.field_types) |name, F| {
            try expect(@hasField(FooBar, name));
            try expect(@FieldType(FooBar, name) == F);
        }
    }

    const Foo = union { a: u32 };
    const Bar = union { b: u64 };

    const FooBar = Merge(Foo, Bar, .{
        .layout = .auto,
        .backer = .{ .arg_type = null },
    });
    try expect(@typeInfo(FooBar) == .@"union");

    const info_0 = @typeInfo(Foo).@"union";
    inline for (info_0.field_names, info_0.field_types) |name, F| {
        try expect(@hasField(FooBar, name));
        try expect(@FieldType(FooBar, name) == F);
    }

    const info_1 = @typeInfo(Foo).@"union";
    inline for (info_1.field_names, info_1.field_types) |name, F| {
        try expect(@hasField(FooBar, name));
        try expect(@FieldType(FooBar, name) == F);
    }
}

pub fn getFirstPresentFieldName(comptime T: type, comptime field_names: []const []const u8) []const u8 {
    return for (field_names) |name| {
        if (@hasField(T, name)) break name;
    } else &.{};
}
