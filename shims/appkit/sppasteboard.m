// NSPasteboard on UIPasteboard, so Cmd+V and Cmd+C in the game's text boxes reach the device's clipboard
// (an addon's import box, a long macro, a chat line). The generated class is a stub that answers nil, so
// pasting did nothing. Text only: the game's edit boxes hold nothing else. #included at the end of the
// generated libspAppKit.m; the stub class has no ivars, so the one shared instance carries no state.
// Reading the clipboard can ask the player to allow it (Settings > Slashplayed > Paste from Other Apps).

static BOOL sp_paste_is_text(id type) {
    if (![type isKindOfClass:NSString.class]) return NO;
    static NSSet *text;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        text = [NSSet setWithObjects:@"public.utf8-plain-text", @"public.plain-text", @"public.text",
                @"NSStringPboardType", @"public.utf16-plain-text", nil];
    });
    return [text containsObject:type];
}

static BOOL sp_paste_has_text(void) {
    return UIPasteboard.generalPasteboard.hasStrings;
}

static void sp_paste_log(const char *what) {
    static atomic_int n;
    if (atomic_fetch_add(&n, 1) < 20) sp_stub_log(what);
}

@implementation NSPasteboard (SPPasteboard)
+ (instancetype)generalPasteboard {
    static NSPasteboard *general;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ general = [[NSPasteboard alloc] init]; });
    return general;
}
+ (instancetype)pasteboardWithName:(NSString *)name { return [self generalPasteboard]; }
- (NSString *)name { return @"Apple CFPasteboard general"; }
- (NSInteger)changeCount { return UIPasteboard.generalPasteboard.changeCount; }

// ---- reading
- (NSArray<NSString *> *)types {
    return sp_paste_has_text() ? @[sp_NSPasteboardTypeString, @"NSStringPboardType"] : @[];
}
- (NSString *)availableTypeFromArray:(NSArray *)types {
    if (!sp_paste_has_text()) return nil;
    for (id type in types)
        if (sp_paste_is_text(type)) return type;
    return nil;
}
- (BOOL)canReadItemWithDataConformingToTypes:(NSArray *)types {
    return [self availableTypeFromArray:types] != nil;
}
- (BOOL)canReadObjectForClasses:(NSArray *)classes options:(NSDictionary *)options {
    return sp_paste_has_text() && [classes containsObject:NSString.class];
}
- (NSString *)stringForType:(NSString *)type {
    if (!sp_paste_is_text(type)) return nil;
    NSString *s = UIPasteboard.generalPasteboard.string;
    sp_paste_log([NSString stringWithFormat:@"NSPasteboard: paste, %lu characters",
                  (unsigned long)s.length].UTF8String);  // the length only: it may be anything
    return s;
}
- (NSData *)dataForType:(NSString *)type {
    return [[self stringForType:type] dataUsingEncoding:NSUTF8StringEncoding];
}
- (id)propertyListForType:(NSString *)type { return [self stringForType:type]; }
- (NSArray *)readObjectsForClasses:(NSArray *)classes options:(NSDictionary *)options {
    if (![classes containsObject:NSString.class]) return @[];
    NSString *s = [self stringForType:sp_NSPasteboardTypeString];
    return s ? @[s] : @[];
}
- (NSArray *)pasteboardItems { return @[]; }

// ---- writing (copy): the clipboard is replaced at the write, as -clearContents then a write is on macOS
- (NSInteger)clearContents { return [self changeCount]; }
- (NSInteger)declareTypes:(NSArray *)types owner:(id)owner { return [self changeCount]; }
- (NSInteger)addTypes:(NSArray *)types owner:(id)owner { return [self changeCount]; }
- (BOOL)setString:(NSString *)string forType:(NSString *)type {
    if (!sp_paste_is_text(type) || ![string isKindOfClass:NSString.class]) return NO;
    UIPasteboard.generalPasteboard.string = string;
    sp_paste_log([NSString stringWithFormat:@"NSPasteboard: copy, %lu characters",
                  (unsigned long)string.length].UTF8String);
    return YES;
}
- (BOOL)setData:(NSData *)data forType:(NSString *)type {
    NSString *s = [data isKindOfClass:NSData.class] ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
    return s && [self setString:s forType:type];
}
- (BOOL)setPropertyList:(id)plist forType:(NSString *)type { return [self setString:plist forType:type]; }
- (BOOL)writeObjects:(NSArray *)objects {
    for (id o in objects)
        if ([o isKindOfClass:NSString.class]) return [self setString:o forType:sp_NSPasteboardTypeString];
    return NO;
}
@end
