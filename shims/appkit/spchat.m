// The on-screen keyboard. The Chat key opens a bar at the top of the screen (the keyboard covers the
// bottom half of a phone in landscape, chat box included) with iOS's text field: the system keyboard,
// dictation, and paste all work in it. Then:
//   Chat (Return): Enter opens the game's chat box, the text is typed, Enter sends it. /sit works.
//   Type: the text is typed into whichever game text box has focus (an addon's), no Enter.
//   Paste: Cmd+V to the game, which reads the device clipboard (sppasteboard.m): fastest for a long
//          import code, which typing would send one key at a time.
// Text reaches the game as key presses, each character on its US-layout key with Shift held where the
// layout needs it, so it reads the same whether the game takes the event's characters or translates the
// key code (UCKeyTranslate, the CoreServices shim). Characters the layout lacks ride on the A key with
// their own characters, which only the first reaches. Included by spevent.m on iPhone and iPad only.

// The HID usage typing c on a US keyboard, whether it needs Shift, and its unshifted character; 0 if none.
static unsigned sp_chat_usage(unichar c, BOOL *shift, unichar *plain) {
    *shift = NO; *plain = c;
    if (c >= 'a' && c <= 'z') return 0x04 + (c - 'a');
    if (c >= 'A' && c <= 'Z') { *shift = YES; *plain = c - 'A' + 'a'; return 0x04 + (c - 'A'); }
    if (c >= '1' && c <= '9') return 0x1E + (c - '1');
    if (c == '0') return 0x27;
    static const char digitsShifted[] = "!@#$%^&*()";
    for (int i = 0; i < 10; i++)
        if (c == (unichar)digitsShifted[i]) { *shift = YES; *plain = i < 9 ? '1' + i : '0'; return i < 9 ? 0x1E + i : 0x27; }
    static const char plainKeys[] = " -=[]\\;'`,./", shiftedKeys[] = " _+{}|:\"~<>?";
    static const unsigned usages[] = {0x2C, 0x2D, 0x2E, 0x2F, 0x30, 0x31, 0x33, 0x34, 0x35, 0x36, 0x37, 0x38};
    for (int i = 0; plainKeys[i]; i++) {
        if (c == (unichar)plainKeys[i]) return usages[i];
        if (i && c == (unichar)shiftedKeys[i]) { *shift = YES; *plain = plainKeys[i]; return usages[i]; }
    }
    return 0;
}

static void sp_chat_type(NSString *text) {
    [text enumerateSubstringsInRange:NSMakeRange(0, text.length) options:NSStringEnumerationByComposedCharacterSequences
                          usingBlock:^(NSString *ch, NSRange r, NSRange er, BOOL *stop) {
        BOOL shift = NO; unichar plain = 0;
        unsigned usage = ch.length == 1 ? sp_chat_usage([ch characterAtIndex:0], &shift, &plain) : 0;
        NSString *ignoring = usage ? [NSString stringWithCharacters:&plain length:1] : ch;
        if (!usage) usage = 0x04;
        if (shift) sp_key_input(0xE1, @"", @"", YES, YES);
        sp_key_input(usage, ch, ignoring, YES, YES);
        sp_key_input(usage, ch, ignoring, NO, YES);
        if (shift) sp_key_input(0xE1, @"", @"", NO, YES);
    }];
}

static void sp_chat_tap(unsigned usage) { sp_touch_key(usage, YES); sp_touch_key(usage, NO); }

// Chat: Enter, the text, Enter. delay gives the game a moment to open and focus its chat box before the
// text arrives (0 runs at once, for the tests).
static void sp_chat_send(NSString *text, NSTimeInterval delay) {
    if (!text.length) return;
    sp_chat_tap(0x28);
    void (^rest)(void) = ^{ sp_chat_type(text); sp_chat_tap(0x28); };
    if (delay <= 0) rest();
    else dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), rest);
}

// Cmd+V: the game pastes from the device clipboard into its focused box.
static void sp_chat_paste(void) {
    sp_touch_key(0xE3, YES); sp_chat_tap(0x19); sp_touch_key(0xE3, NO);
}

@interface SPChatComposer : UIView <UITextFieldDelegate>
@property(nonatomic, readonly) UITextField *field;
- (void)openIn:(UIView *)host;
- (void)close;
@end

// The quick row under the bar. A /command runs at once (emotes, /roll, /afk); a phrase goes into the
// field, after anything already typed, so it can follow /p, /g, or /w Name before Chat sends it,
// rather than landing in whichever channel the game last used.
static NSArray<NSString *> *sp_chat_quick_items(void) {
    return @[@"/sit", @"/sleep", @"/dance", @"/wave", @"/bow", @"/cheer", @"/lol", @"/thank", @"/roll", @"/afk",
             @"lol", @"gg", @"ty", @"np", @"gl", @"gei", @"brb", @"omw", @"inv", @"inv pls", @"lfg", @"dps", @"tank",
             @"heals"];
}
// The row starts with the channels: a tap puts that channel's command at the front of the line, in place
// of any channel already there, so the line goes where it's pointed rather than to the last channel used.
static NSArray<NSArray<NSString *> *> *sp_chat_channels(void) {
    return @[@[@"/s", @"Say"], @[@"/p", @"Party"], @[@"/g", @"Guild"], @[@"/raid", @"Raid"], @[@"/i", @"Instance"],
             @[@"/w", @"Whisper"], @[@"/r", @"Reply"], @[@"/y", @"Yell"], @[@"/o", @"Officer"], @[@"/rw", @"Raid warning"],
             @[@"/1", @"General"], @[@"/2", @"Trade"]];
}
// The line with its leading channel command swapped for this one (a whisper's name goes with its /w).
static NSString *sp_chat_with_channel(NSString *text, NSString *channel) {
    NSMutableArray<NSString *> *words = [[text componentsSeparatedByString:@" "] mutableCopy];
    NSString *first = words.firstObject.lowercaseString;
    BOOL known = NO;
    for (NSArray<NSString *> *c in sp_chat_channels()) known = known || [c[0] isEqualToString:first];
    if (known && [first isEqualToString:channel]) return text;  // already there: keep a whisper's name
    if (known) {
        [words removeObjectAtIndex:0];
        if (([first isEqualToString:@"/w"]) && words.count) [words removeObjectAtIndex:0];
    }
    NSString *rest = [words componentsJoinedByString:@" "];
    while ([rest hasPrefix:@" "]) rest = [rest substringFromIndex:1];
    return [NSString stringWithFormat:@"%@ %@", channel, rest];
}
static const CGFloat sp_chat_row = 46, sp_chat_quick_row = 40;

@implementation SPChatComposer {
    UITextField *_field;
    NSArray<UIButton *> *_buttons;
    UIScrollView *_quick;
    __weak UIView *_host;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    UIColor *gold = [UIColor colorWithRed:0.78 green:0.73 blue:0.59 alpha:1];
    self.backgroundColor = [UIColor colorWithWhite:0.06 alpha:0.9];
    self.layer.cornerRadius = 10;
    self.layer.borderWidth = 1.5;
    self.layer.borderColor = gold.CGColor;
    self.layer.zPosition = 1400;  // over the keys and the performance overlay
    self.accessibilityIdentifier = @"sp.chat";
    _field = [UITextField new];
    _field.delegate = self;
    _field.textColor = UIColor.whiteColor;
    _field.tintColor = gold;
    _field.font = [UIFont systemFontOfSize:17];
    _field.attributedPlaceholder = [[NSAttributedString alloc] initWithString:@"Message, /command, or text for a box"
        attributes:@{NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:0.4]}];
    _field.returnKeyType = UIReturnKeySend;
    _field.keyboardAppearance = UIKeyboardAppearanceDark;
    _field.clearButtonMode = UITextFieldViewModeWhileEditing;
    _field.accessibilityIdentifier = @"sp.chat-field";
    [self addSubview:_field];
    NSMutableArray *buttons = [NSMutableArray array];
    for (NSArray *info in @[@[@"Chat", @"sp.chat-send"], @[@"Type", @"sp.chat-type"], @[@"Paste", @"sp.chat-paste"],
                            @[@"✕", @"sp.chat-cancel"]]) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:info[0] forState:UIControlStateNormal];
        b.tintColor = gold;
        b.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
        b.accessibilityIdentifier = info[1];
        [b addTarget:self action:@selector(tapped:) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:b];
        [buttons addObject:b];
    }
    _buttons = buttons;
    // One swipeable line of chips, so the list can grow without crowding a phone's width.
    _quick = [UIScrollView new];
    _quick.showsHorizontalScrollIndicator = NO;
    _quick.alwaysBounceHorizontal = YES;
    _quick.accessibilityIdentifier = @"sp.chat-quick";
    [self addSubview:_quick];
    UIFont *chipFont = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    __block CGFloat x = 8;
    UIColor *blue = [UIColor colorWithRed:0.55 green:0.78 blue:1 alpha:1];
    void (^add)(NSString *, NSString *, UIColor *, SEL) = ^(NSString *title, NSString *identifier, UIColor *tint, SEL action) {
        UIButton *chip = [UIButton buttonWithType:UIButtonTypeSystem];
        [chip setTitle:title forState:UIControlStateNormal];
        chip.tintColor = tint;
        chip.titleLabel.font = chipFont;
        chip.backgroundColor = [UIColor colorWithWhite:1 alpha:0.1];
        chip.layer.cornerRadius = 8;
        chip.accessibilityIdentifier = identifier;
        [chip addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
        CGFloat w = ceil([title sizeWithAttributes:@{NSFontAttributeName: chipFont}].width) + 22;
        chip.frame = CGRectMake(x, 4, MAX(w, 44), sp_chat_quick_row - 10);
        x += chip.frame.size.width + 6;
        [self->_quick addSubview:chip];
    };
    for (NSArray<NSString *> *c in sp_chat_channels())
        add([NSString stringWithFormat:@"%@ %@", c[0], c[1]], [@"sp.chat-channel-" stringByAppendingString:c[0]],
            blue, @selector(channelTapped:));
    for (NSString *item in sp_chat_quick_items())
        add(item, [@"sp.chat-quick-" stringByAppendingString:item], [item hasPrefix:@"/"] ? gold : UIColor.whiteColor,
            @selector(quickTapped:));
    _quick.contentSize = CGSizeMake(x + 2, sp_chat_quick_row - 2);
    return self;
}
- (UITextField *)field { return _field; }
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat h = sp_chat_row, x = self.bounds.size.width - 6;
    for (UIButton *b in _buttons.reverseObjectEnumerator) {
        CGFloat w = [b.currentTitle isEqualToString:@"✕"] ? 40 : 58;
        x -= w;
        b.frame = CGRectMake(x, 0, w, h);
    }
    _field.frame = CGRectMake(12, 0, MAX(0, x - 18), h);
    _quick.frame = CGRectMake(0, sp_chat_row - 4, self.bounds.size.width, sp_chat_quick_row);
}
- (void)channelTapped:(UIButton *)chip {
    NSString *channel = [chip.accessibilityIdentifier substringFromIndex:@"sp.chat-channel-".length];
    _field.text = sp_chat_with_channel(_field.text ?: @"", channel);
}
- (void)quickTapped:(UIButton *)chip {
    NSString *item = chip.currentTitle;
    if ([item hasPrefix:@"/"]) {
        [self close];
        sp_chat_send(item, 0.25);
        return;
    }
    NSString *text = _field.text ?: @"";
    if (text.length && ![text hasSuffix:@" "]) text = [text stringByAppendingString:@" "];
    _field.text = [text stringByAppendingString:item];
}
- (void)openIn:(UIView *)host {
    _host = host;
    UIEdgeInsets safe = host.safeAreaInsets;
    CGFloat room = host.bounds.size.width - safe.left - safe.right - 16;
    CGFloat w = MIN(room, 720);
    self.frame = CGRectMake(safe.left + 8 + (room - w) / 2, safe.top + 8, w, sp_chat_row + sp_chat_quick_row);
    [host addSubview:self];
    [_field becomeFirstResponder];
}
- (void)close {
    [_field resignFirstResponder];
    _field.text = @"";
    [self removeFromSuperview];
    [_host becomeFirstResponder];  // the game view takes the hardware keyboard's presses again
}
- (void)tapped:(UIButton *)b {
    NSString *which = b.accessibilityIdentifier, *text = _field.text ?: @"";
    [self close];
    // After the close, so the game view has its keyboard back before the keys arrive.
    if ([which isEqualToString:@"sp.chat-send"]) sp_chat_send(text, 0.25);
    else if ([which isEqualToString:@"sp.chat-type"]) sp_chat_type(text);
    else if ([which isEqualToString:@"sp.chat-paste"]) sp_chat_paste();
}
- (BOOL)textFieldShouldReturn:(UITextField *)field {
    [self tapped:_buttons[0]];
    return NO;
}
- (BOOL)textField:(UITextField *)field shouldChangeCharactersInRange:(NSRange)range replacementString:(NSString *)string {
    // The game caps a chat line itself; Type can fill an addon's larger box, so the field allows 4096.
    return field.text.length - range.length + string.length <= 4096;
}
@end

static SPChatComposer *sp_chat_composer;
static void sp_chat_open(UIView *host) {
    if (!sp_chat_composer) sp_chat_composer = [[SPChatComposer alloc] initWithFrame:CGRectZero];
    if (sp_chat_composer.superview) { [sp_chat_composer close]; return; }  // the key toggles it
    [sp_chat_composer openIn:host];
}
