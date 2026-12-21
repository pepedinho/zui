pub const Mods = packed struct {
    ctrl: bool = false,
    alt: bool = false,
    shift: bool = false,
};

pub const KeyCode = union(enum) {
    char: u21,
    enter,
    tab,
    backspace,
    delete,
    escape,
    up,
    down,
    left,
    right,
    home,
    end,
    page_up,
    page_down,
};

pub const Key = struct {
    code: KeyCode,
    mods: Mods = .{},
};

pub const Event = union(enum) {
    key: Key,
};
