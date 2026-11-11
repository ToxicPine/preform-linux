//! Desktop mesh import state, driven by SDK tasks and private future scenes.
const native_context = @import("../native/context.zig");
const std = @import("std");
const qt = @import("libqt6zig");
const qml = @import("../qt/object.zig");
const model = @import("model_loader.zig");
const multiplicity = @import("multiplicity.zig");
const history = @import("../project/history.zig");
const abi = @import("../qt/abi.zig");
const ReturnStatus = @import("../task/status.zig").ReturnStatus;
const allocator = std.heap.c_allocator;
const Object = qml.Object(State);
const LoaderObject = qml.Object(model.Loader);
const Type = qt.qmetatype_enums.Type;
const Call = qt.qobjectdefs_enums.Call;
const target_signals = .{ "2sceneChanged()", "2activeBuildVolumeIndexChanged()", "2activePrintSettingChanged()", "2buildVolumeCountChanged()" };
const Interaction = enum(c_int) {
    Idle,
    LoadingSTLOBJ,
    LoadingMultiModelMetadata,
    RepairingSTLOBJ,
    PostProcessingSTLOBJ,
    ScalingTooSmall,
    ScalingTooBig,
    PromptMultiModel,
    PromptRepair,
    PromptTooSmall,
    PromptTooBig,
    ShowErrors,
    ShowWarnings,
    Finished,
    Canceled,
    Aborted,
    CheckTooSmall,
    CheckTooBig,
    CheckErrors,
    CheckWarnings,
};
const MethodContract = struct {
    signature: []const u8,
    result: []const u8 = "void",
    arguments: []const []const u8 = &.{},
    kind: enum { method, signal, slot } = .method,
    constant: bool = false,
    cloned: bool = false,
};
// One declaration determines both Qt's method order and named dispatch IDs.
const methods = .{
    .interactionChanged = MethodContract{ .signature = "interactionChanged()", .kind = .signal },
    .stateChanged = MethodContract{ .signature = "stateChanged()", .kind = .signal },
    .taskReturning = MethodContract{ .signature = "on_Task_returning(PreForm::Task::I_Task::ReturnStatus)", .arguments = &.{"returnStatus"}, .kind = .slot },
    .processLoading = MethodContract{ .signature = "qml_ProcessSTLOBJLoading(Core::QmlScene*)", .result = "PreForm::Task::TaskHandle*", .arguments = &.{"scene"} },
    .isProcessing = MethodContract{ .signature = "qml_IsInProcessingState()", .result = "bool", .constant = true },
    .startLoading = MethodContract{ .signature = "qml_StartSTLOBJLoading(double,double)", .arguments = &.{ "chordalToleranceUm", "angleToleranceDeg" } },
    .resolveMultiModel = MethodContract{ .signature = "qml_ResolveMultiModel(bool,bool)", .arguments = &.{ "split", "preserveLayout" } },
    .resolveMultiModelDefault = MethodContract{ .signature = "qml_ResolveMultiModel(bool)", .arguments = &.{"split"}, .cloned = true },
    .ignoreBrokenModels = MethodContract{ .signature = "qml_IgnoreBrokenModels(bool)", .arguments = &.{"ignoreBrokenModels"} },
    .scaleSmallModels = MethodContract{ .signature = "qml_ScaleTooSmallModels(bool)", .arguments = &.{"shouldUseInches"} },
    .scaleLargeModels = MethodContract{ .signature = "qml_ScaleTooBigModels(bool)", .arguments = &.{"autoShrink"} },
    .reset = MethodContract{ .signature = "qml_Reset()" },
    .importModels = MethodContract{ .signature = "qml_ImportModelsAndMaybeMakeAModelGroup(PreForm::ProjectCommandRunner*,PreForm::ProjectInfoProvider*)", .arguments = &.{ "commandRunner", "projectInfo" } },
    .getErrors = MethodContract{ .signature = "qml_GetErrors()", .result = "QString", .constant = true },
    .getWarnings = MethodContract{ .signature = "qml_GetWarnings()", .result = "QString", .constant = true },
    .getImportedScene = MethodContract{ .signature = "qml_getImportedScene()", .result = "PreForm::Core::QmlScene*", .constant = true },
    .targetChanged = MethodContract{ .signature = "targetChanged()", .kind = .slot },
};
const Method = std.meta.FieldEnum(@TypeOf(methods));
var interaction_type: c_int = 0;
const Flags = struct { errors: bool = false, repair: bool = false, small: bool = false, large: bool = false };
const MultiModelChoice = enum { combined, separate, preserve_layout };
const ImportBehavior = @import("behavior.zig").ImportBehavior;
const RootedObjects = @import("../qt/rooted_objects.zig").RootedObjects;
const PropertyContract = struct {
    type_name: []const u8 = "bool",
    behavior_field: ?[]const u8 = null,
    writable: bool = true,
    enum_or_flag: bool = false,
};
const properties = .{
    .currentInteraction = PropertyContract{ .type_name = "LoadInteraction", .writable = false, .enum_or_flag = true },
    .scanToModelMode = PropertyContract{ .behavior_field = "scan" },
    .headlessMode = PropertyContract{ .behavior_field = "headless" },
    .shouldGroupImportedModels = PropertyContract{ .behavior_field = "grouping" },
    .importedModelsGroupName = PropertyContract{ .type_name = "QString" },
    .fileUrls = PropertyContract{ .type_name = "QList<QUrl>", .enum_or_flag = true },
    .importForModelReload = PropertyContract{ .behavior_field = "reload" },
    .silentModelReload = PropertyContract{ .behavior_field = "silent_reload" },
    .shouldForceImportAsMultiModel = PropertyContract{ .behavior_field = "force_split" },
};
const Property = std.meta.FieldEnum(@TypeOf(properties));

pub const State = struct {
    pub const qt_class_name = "PreForm::LibPreForm::QmlImportSTLOBJState";
    object: qt.QObject,
    loader: *model.Loader,
    interaction: Interaction = .Idle,
    configured: ImportBehavior = .{},
    operation: ImportBehavior = .{},
    behavior_captured: bool = false,
    urls: qt.QVariant,
    group: qt.QVariant,
    errors: qt.QVariant,
    warnings: qt.QVariant,
    sources: qt.QVariant,
    tessellation: model.Tessellation = .{},
    multi_model_choice: MultiModelChoice = .combined,
    metadata_read: ?multiplicity.MetadataRead = null,
    task: ?qt.QObject = null,
    future: ?qt.QObject = null,
    target: ?qt.QObject = null,
    volume: i32 = -1,
    target_changed: bool = false,
    committing: bool = false,
    committed: bool = false,
    flags: Flags = .{},
    owned: RootedObjects = .{},

    pub fn register() !void {
        _ = try abi.urlListType();
        if (interaction_type == 0) interaction_type = abi.preform_register_enum_type(qt_class_name ++ "::LoadInteraction", false);
        if (interaction_type <= 0) return error.ImportInteractionTypeUnavailable;
        try Object.register("LibPreForm", "QmlImportSTLOBJState");
    }

    pub fn metaObjectReady(meta: qt.QMetaObject) !void {
        if (!abi.preform_set_enum_owner(interaction_type, @ptrCast(meta.ptr))) return error.ImportInteractionOwnerUnavailable;
    }

    pub fn describe(builder: qt.QMetaObjectBuilder) void {
        const enum_type = qt.QMetaType.new4(interaction_type);
        defer enum_type.delete();
        const enumeration = builder.addEnumerator("LoadInteraction");
        defer enumeration.delete();
        enumeration.setIsScoped(true);
        enumeration.setMetaType(enum_type);
        inline for (std.meta.fields(Interaction)) |field| _ = enumeration.addKey(field.name, field.value);
        inline for (std.meta.fields(@TypeOf(methods))) |field| {
            const contract = @field(methods, field.name);
            const method = switch (contract.kind) {
                .signal => builder.addSignal(contract.signature),
                .slot => builder.addSlot(contract.signature),
                .method => builder.addMethod2(contract.signature, contract.result),
            };
            if (contract.kind == .slot) method.setAccess(qt.qmetaobject_enums.Access.Private);
            method.setParameterNames(allocator, contract.arguments);
            if (contract.constant) method.setConst();
            if (contract.cloned) method.setAttributes(qt.qmetaobject_enums.Attributes.Cloned);
            method.delete();
        }
        inline for (std.meta.fields(@TypeOf(properties))) |field| {
            const contract = @field(properties, field.name);
            const id = @field(Property, field.name);
            const notify: Method = if (id == .currentInteraction) .interactionChanged else .stateChanged;
            const property = if (id == .currentInteraction)
                builder.addProperty4(field.name, contract.type_name, enum_type, @intFromEnum(notify))
            else
                builder.addProperty32(field.name, contract.type_name, @intFromEnum(notify));
            property.setEnumOrFlag(contract.enum_or_flag);
            property.setDesignable(true);
            property.setStored(true);
            property.setStdCppSet(false);
            property.setReadable(true);
            property.setWritable(contract.writable);
            property.delete();
        }
    }

    pub fn init(object: qt.QObject) !*State {
        const child = try LoaderObject.create(object);
        errdefer child.delete();
        const self = try allocator.create(State);
        const url_type = qt.QMetaType.new4(try abi.urlListType());
        defer url_type.delete();
        self.* = .{ .object = object, .loader = LoaderObject.from(child), .urls = qt.QVariant.new2(url_type), .group = qt.QVariant.new24(""), .errors = qt.QVariant.new24(""), .warnings = qt.QVariant.new24(""), .sources = qt.QVariant.new() };
        return self;
    }

    pub fn deinit(self: *State) void {
        self.reset(false);
        self.urls.delete();
        self.group.delete();
        self.errors.delete();
        self.warnings.delete();
        self.sources.delete();
        self.owned.deinit();
        allocator.destroy(self);
    }

    pub fn dispatch(self: *State, call: i32, index: i32, args: qml.Args) !void {
        if (call == Call.ReadProperty or call == Call.WriteProperty) {
            if (index < 0 or index >= std.meta.fields(Property).len) return error.InvalidImportProperty;
            const property: Property = @enumFromInt(index);
            switch (property) {
                .currentInteraction => qml.arg(c_int, args, 0).* = @intFromEnum(self.interaction),
                .importedModelsGroupName, .fileUrls => {
                    const field = if (property == .importedModelsGroupName) &self.group else &self.urls;
                    const type_id = if (property == .importedModelsGroupName) Type.QString else try abi.urlListType();
                    if (call == Call.ReadProperty) copyValue(type_id, args, field.constData().?) else {
                        const value = qml.variant(type_id, args[0].?);
                        defer value.delete();
                        const meta = field.metaType();
                        defer meta.delete();
                        if (meta.equals(field.constData(), value.constData())) return;
                        field.swap(value);
                        self.emit(.stateChanged);
                    }
                },
                else => inline for (std.meta.fields(@TypeOf(properties))) |field| {
                    const contract = @field(properties, field.name);
                    if (contract.behavior_field) |name| {
                        if (property == @field(Property, field.name)) {
                            const value = &@field(self.configured, name);
                            if (call == Call.ReadProperty) qml.arg(bool, args, 0).* = value.* else {
                                const next = qml.arg(bool, args, 0).*;
                                if (value.* == next) return;
                                value.* = next;
                                self.emit(.stateChanged);
                            }
                            return;
                        }
                    }
                },
            }
            return;
        }
        if (call != Call.InvokeMetaMethod) return;
        if (index < 0 or index >= std.meta.fields(Method).len) return error.InvalidImportMethod;
        self.invoke(@enumFromInt(index), args) catch |err| self.failError(err);
    }

    fn invoke(self: *State, method: Method, args: qml.Args) !void {
        switch (method) {
            .taskReturning => {
                if (!self.processing() or self.task == null or self.object.sender().ptr != self.task.?.ptr) return;
                self.task = null;
                switch (qml.arg(ReturnStatus, args, 1).*) {
                    .succeeded => try self.returned(),
                    .failed => if (self.interaction == .LoadingMultiModelMetadata) {
                        self.clearMetadata();
                        self.failError(error.ModelMetadataReadFailed);
                    } else self.failLoader(),
                    .canceled => {
                        self.clearMetadata();
                        self.transition(.Canceled);
                    },
                    else => {},
                }
            },
            .processLoading => {
                if (args[0] != null) qml.arg(?*anyopaque, args, 0).* = null;
                if (!self.processing() or self.task != null) return;
                // A derived QML state's entered handler sets reload modes after
                // ImportSTLOBJState's entered handler starts the operation. Freeze
                // them when the first task is requested, after both handlers run.
                if (!self.behavior_captured) {
                    self.operation = self.configured;
                    self.behavior_captured = true;
                    self.multi_model_choice = if (self.operation.force_split) .separate else .combined;
                    const source_needs_metadata = multiplicity.needed(try native_context.library(), self.sources);
                    self.transition(if (self.operation.needsMetadata(source_needs_metadata)) .LoadingMultiModelMetadata else .LoadingSTLOBJ);
                }
                try self.validate();
                const info_scene = self.target.?.property("scene");
                defer info_scene.delete();
                if (qml.arg(?*anyopaque, args, 1).* != objectPointer(info_scene)) return error.ModelImportTargetChanged;
                const pointer = if (self.interaction == .LoadingMultiModelMetadata) metadata: {
                    const read = try multiplicity.MetadataRead.init(try native_context.library(), self.sources);
                    self.metadata_read = read;
                    break :metadata @as(?*anyopaque, @ptrCast(read.task.ptr));
                } else if (self.interaction == .LoadingSTLOBJ)
                    try self.loader.createReadFiles(self.sources, .{ .tessellation = self.tessellation, .split_models = self.multi_model_choice != .combined })
                else
                    self.loader.createReadPhase(switch (self.interaction) {
                        .RepairingSTLOBJ => .Repair,
                        .PostProcessingSTLOBJ => .PostProcess,
                        .ScalingTooSmall => .ScaleSmall,
                        .ScalingTooBig => .ScaleLarge,
                        else => unreachable,
                    }, .skip_failed);
                if (pointer == null) {
                    self.failLoader();
                    return;
                }
                // A task that cannot be adopted has already been deleted.
                const task = self.owned.adopt(self.object, .{ .ptr = @ptrCast(pointer.?) }) catch |err| {
                    self.clearMetadata();
                    return err;
                };
                self.task = task;
                const connection = qt.QObject.connect5(task, "2returning(PreForm::Task::I_Task::ReturnStatus)", self.object, "1on_Task_returning(PreForm::Task::I_Task::ReturnStatus)", qt.qnamespace_enums.ConnectionType.UniqueConnection);
                connection.delete();
                if (args[0] != null) qml.arg(?*anyopaque, args, 0).* = pointer;
            },
            .isProcessing => if (args[0] != null) {
                qml.arg(bool, args, 0).* = self.processing();
            },
            .startLoading => try self.begin(qml.arg(f64, args, 1).*, qml.arg(f64, args, 2).*),
            .resolveMultiModel, .resolveMultiModelDefault => if (self.interaction == .PromptMultiModel) {
                try self.validate();
                self.multi_model_choice = if (!qml.arg(bool, args, 1).*) .combined else if (method == .resolveMultiModel and qml.arg(bool, args, 2).*) .preserve_layout else .separate;
                self.transition(.LoadingSTLOBJ);
            },
            .ignoreBrokenModels => if (self.interaction == .PromptRepair) {
                try self.validate();
                self.transition(if (qml.arg(bool, args, 1).*) .PostProcessingSTLOBJ else .RepairingSTLOBJ);
            },
            .scaleSmallModels => if (self.interaction == .PromptTooSmall) {
                try self.validate();
                if (qml.arg(bool, args, 1).*) self.transition(.ScalingTooSmall) else try self.checkBig();
            },
            .scaleLargeModels => if (self.interaction == .PromptTooBig) {
                try self.validate();
                if (qml.arg(bool, args, 1).*) self.transition(.ScalingTooBig) else try self.finish();
            },
            .reset => self.reset(true),
            .importModels => _ = try self.commit(qml.arg(?*anyopaque, args, 1).*, qml.arg(?*anyopaque, args, 2).*),
            .getErrors, .getWarnings => copyValue(Type.QString, args, (if (method == .getErrors) self.errors else self.warnings).constData().?),
            .getImportedScene => if (args[0] != null) {
                qml.arg(?*anyopaque, args, 0).* = if (self.future) |scene| @ptrCast(scene.ptr) else null;
            },
            .targetChanged => if (!self.committing and !self.committed and self.interaction != .Idle) {
                self.target_changed = true;
            },
            .interactionChanged, .stateChanged => {},
        }
    }

    fn begin(self: *State, chordal: f64, angle: f64) !void {
        if (self.processing()) return;
        self.reset(true);
        self.operation = self.configured;
        if (self.loader.operation != null and !self.loader.status.isTerminal()) return error.ModelImportStillStopping;
        const tessellation: model.Tessellation = .{ .chordal_um = chordal, .angle_deg = angle };
        if (!tessellation.isValid()) return error.InvalidModelTolerances;
        const list = qml.variant(self.urls.typeId(), self.urls.constData().?);
        defer list.delete();
        if (!list.convert2(Type.QVariantList)) return error.InvalidModelFileList;
        const values = list.toList(allocator);
        defer allocator.free(values);
        defer for (values) |value| value.delete();
        if (values.len == 0) return error.InvalidModelFileList;
        for (values) |value| {
            const url = value.toUrl();
            defer url.delete();
            if (!url.isLocalFile()) return error.InvalidModelFileList;
        }
        self.sources.swap(list);
        self.tessellation = tessellation;
        self.multi_model_choice = if (self.operation.force_split) .separate else .combined;
        const configured = try native_context.get();
        self.target = .{ .ptr = @ptrCast(configured.project_info) };
        const active = self.target.?.property("activeBuildVolumeIndex");
        defer active.delete();
        self.volume = active.toInt();
        if (self.volume < 0) return error.ModelImportTargetUnavailable;
        inline for (target_signals) |signature| {
            const connection = qt.QObject.connect5(self.target.?, signature, self.object, "1targetChanged()", qt.qnamespace_enums.ConnectionType.UniqueConnection);
            connection.delete();
        }
        self.transition(if (self.operation.needsMetadata(multiplicity.needed(configured.library, self.sources))) .LoadingMultiModelMetadata else .LoadingSTLOBJ);
    }

    fn validate(self: *State) !void {
        if (self.target_changed) return error.ModelImportTargetChanged;
        const info = self.target orelse return error.ModelImportTargetUnavailable;
        const active = info.property("activeBuildVolumeIndex");
        defer active.delete();
        if (active.toInt() != self.volume) return error.ModelImportTargetChanged;
    }

    fn returned(self: *State) !void {
        try self.validate();
        if (self.interaction == .LoadingMultiModelMetadata) {
            const multiple = (self.metadata_read orelse return error.ModelMetadataUnavailable).multiple();
            self.clearMetadata();
            self.transition(if (multiple and !self.operation.headless and !self.operation.force_split) .PromptMultiModel else .LoadingSTLOBJ);
            return;
        }
        try self.collect();
        switch (self.interaction) {
            .LoadingSTLOBJ => {
                self.transition(if (!self.flags.repair) .PostProcessingSTLOBJ else switch (self.operation.repairDecision()) {
                    .prompt => .PromptRepair,
                    .repair => .RepairingSTLOBJ,
                    .skip => .PostProcessingSTLOBJ,
                });
            },
            .RepairingSTLOBJ => self.transition(.PostProcessingSTLOBJ),
            .PostProcessingSTLOBJ => if (self.flags.small and !self.operation.skipSizePrompts()) {
                self.transition(.PromptTooSmall);
            } else try self.checkBig(),
            .ScalingTooSmall => try self.checkBig(),
            .ScalingTooBig => try self.finish(),
            else => unreachable,
        }
    }

    fn collect(self: *State) !void {
        const data = self.loader.metadata(true);
        defer data.delete();
        const rows = data.toList(allocator);
        defer allocator.free(rows);
        defer for (rows) |row| row.delete();
        if (rows.len == 0) return error.ModelReaderReturnedNoModels;
        var errors: std.ArrayList(u8) = .empty;
        defer errors.deinit(allocator);
        var warnings: std.ArrayList(u8) = .empty;
        defer warnings.deinit(allocator);
        var flags: Flags = .{};
        for (rows) |row| {
            var fields = row.toMap(allocator);
            defer freeMap(&fields);
            flags.errors = flags.errors or (fields.get("hasError") orelse return error.ModelMetadataUnavailable).toBool();
            flags.repair = flags.repair or (fields.get("needsRepair") orelse return error.ModelMetadataUnavailable).toBool();
            flags.small = flags.small or (fields.get("likelyInches") orelse return error.ModelMetadataUnavailable).toBool();
            flags.large = flags.large or (fields.get("tooBig") orelse return error.ModelMetadataUnavailable).toBool();
            try appendMessages(&errors, fields.get("errors") orelse return error.ModelMetadataUnavailable);
            try appendMessages(&warnings, fields.get("warnings") orelse return error.ModelMetadataUnavailable);
        }
        const error_text = qt.QVariant.new24(errors.items);
        defer error_text.delete();
        self.errors.swap(error_text);
        const warning_text = qt.QVariant.new24(warnings.items);
        defer warning_text.delete();
        self.warnings.swap(warning_text);
        self.flags = flags;
    }

    fn checkBig(self: *State) !void {
        if (self.flags.large and !self.operation.skipSizePrompts()) self.transition(.PromptTooBig) else try self.finish();
    }

    fn finish(self: *State) !void {
        try self.validate();
        const scene = self.loader.importScene(.unplaced) orelse {
            self.failLoader();
            return;
        };
        self.future = try self.owned.adopt(self.object, .{ .ptr = @ptrCast(scene) });
        if (self.flags.errors and self.operation.diagnosticDecision() != .ignore) {
            self.transition(if (self.operation.diagnosticDecision() == .abort) .Aborted else .ShowErrors);
            return;
        }
        const warning = self.warnings.toString(allocator);
        defer allocator.free(warning);
        self.transition(if (warning.len == 0) .Finished else switch (self.operation.diagnosticDecision()) {
            .ignore => .Finished,
            .abort => .Aborted,
            .prompt => .ShowWarnings,
        });
    }

    fn commit(self: *State, runner: ?*anyopaque, info: ?*anyopaque) !bool {
        if (self.committed) return true;
        switch (self.interaction) {
            .Finished, .ShowWarnings, .ShowErrors, .Aborted => {},
            else => return false,
        }
        const incoming = self.future orelse return false;
        try self.validate();
        const expected = history.availableRunner() orelse return error.ModelImportTargetUnavailable;
        if (runner != @as(?*anyopaque, @ptrCast(expected.ptr)) or info != @as(?*anyopaque, @ptrCast(self.target.?.ptr))) return error.ModelImportTargetChanged;
        // ModelReloadState passes this private, unplaced scene to native support
        // replacement and owns the single history command after that task succeeds.
        const incoming_count = incoming.property("modelCount");
        defer incoming_count.delete();
        if (self.operation.reload) {
            self.committed = true;
            self.transition(.Finished);
            return true;
        }
        self.committing = true;
        defer self.committing = false;
        const placed = self.loader.importScene(.{ .commit = .{ .preserve_layout = self.multi_model_choice == .preserve_layout, .group_name = if (self.operation.grouping) self.group else null } }) orelse return error.ModelImportPlacementFailed;
        const scene = try self.owned.adopt(self.object, .{ .ptr = @ptrCast(placed) });
        if (incoming_count.toInt() > 0 and !try history.pushScene(scene, self.volume, "Import Models")) return error.ModelImportTargetChanged;
        // The desktop caches the final placed scene after commit. Reload keeps
        // its imported-only scene for the separate support-replacement task.
        self.future = scene;
        self.committed = true;
        self.transition(.Finished);
        return true;
    }

    fn reset(self: *State, notify: bool) void {
        const previous = self.interaction;
        self.interaction = .Idle;
        if (self.target) |info| inline for (target_signals) |signature| {
            _ = info.disconnect22(signature, self.object);
        };
        const pending = self.task;
        self.task = null;
        self.clearMetadata();
        self.multi_model_choice = .combined;
        self.behavior_captured = false;
        if (pending) |task| {
            const result = qml.invoke(task, "cancel()", &.{}) catch null;
            if (result) |value| value.delete();
        }
        self.task = null;
        self.future = null;
        self.target = null;
        self.target_changed = false;
        self.committing = false;
        self.committed = false;
        // A reader that is still stopping keeps its task and scenes.
        if (self.loader.status.isTerminal()) self.owned.clear();
        inline for (.{ "errors", "warnings" }) |field| {
            const empty = qt.QVariant.new24("");
            defer empty.delete();
            @field(self, field).swap(empty);
        }
        self.flags = .{};
        if (notify and previous != .Idle) self.emit(.interactionChanged);
    }

    fn processing(self: *State) bool {
        return self.interaction == .LoadingMultiModelMetadata or self.interaction == .LoadingSTLOBJ or self.interaction == .RepairingSTLOBJ or self.interaction == .PostProcessingSTLOBJ or self.interaction == .ScalingTooSmall or self.interaction == .ScalingTooBig;
    }

    fn clearMetadata(self: *State) void {
        if (self.metadata_read) |read| read.deinit();
        self.metadata_read = null;
    }

    fn failLoader(self: *State) void {
        const text = self.loader.message.toString(allocator);
        defer allocator.free(text);
        self.fail(if (text.len > 0) text else "The model could not be imported.");
    }

    fn failError(self: *State, err: anyerror) void {
        self.fail(switch (err) {
            error.ModelImportTargetChanged => "The project changed while the model was loading. Import the model again.",
            error.InvalidModelTolerances => "Choose valid model import tolerances.",
            error.InvalidModelFileList => "Choose a local model file.",
            error.ModelImportStillStopping => "The previous import is stopping. Try again after it finishes.",
            else => "The model could not be imported.",
        });
    }

    fn fail(self: *State, text: []const u8) void {
        const value = qt.QVariant.new24(text);
        defer value.delete();
        self.errors.swap(value);
        self.transition(if (self.operation.diagnosticDecision() != .prompt) .Aborted else .ShowErrors);
    }

    fn transition(self: *State, interaction: Interaction) void {
        if (self.interaction == interaction) return;
        self.interaction = interaction;
        self.emit(.interactionChanged);
    }

    fn emit(self: *State, comptime signal: Method) void {
        var args = [_]?*anyopaque{null};
        if (@field(methods, @tagName(signal)).kind != .signal) @compileError("Expected an import-controller signal");
        Object.emit(self.object, @intFromEnum(signal), &args);
    }
};

fn copyValue(type_id: i32, args: qml.Args, source: *const anyopaque) void {
    if (args[0]) |destination| {
        qt.QMetaType.destruct(type_id, destination);
        _ = qt.QMetaType.construct(type_id, destination, source);
    }
}

fn objectPointer(value: qt.QVariant) ?*anyopaque {
    if (value.constData() == null or value.isNull()) return null;
    return @as(*const ?*anyopaque, @ptrCast(@alignCast(value.constData().?))).*;
}

fn appendMessages(output: *std.ArrayList(u8), value: qt.QVariant) !void {
    const strings = value.toStringList(allocator);
    defer allocator.free(strings);
    defer for (strings) |text| allocator.free(text);
    for (strings) |text| {
        if (output.items.len > 0) try output.append(allocator, '\n');
        try output.appendSlice(allocator, text);
    }
}

fn freeMap(map: *std.array_hash_map.String(qt.QVariant)) void {
    for (map.keys()) |key| allocator.free(key);
    for (map.values()) |value| value.delete();
    map.deinit(allocator);
}
