// Optional touch-owned keyboard keys, all the same square that drags to a new spot like R. Ctrl, Shift,
// Alt, and Space hold their key while touched. Menu and Layout are tap keys: a tap that doesn't drag
// sends their keys (Esc; Ctrl+Shift+Alt+F12, which SPTouchBars binds to its layout editor) on lift, so
// dragging one to move it never opens anything. Zoom turns a vertical swipe on it into the scroll wheel
// (up zooms in, as the wheel turned up does); to move it, hold it still until it reads Move, then drag.
// Tap keys and Zoom start shown; the held keys start hidden.
static NSString *const sp_keyboard_size_key = @"sp_keyboard_size";
// 44 is the slider's 58% (of 76, the original default): small enough to leave the game visible on a phone.
static const CGFloat sp_keyboard_default_size = 44, sp_keyboard_min_size = 44, sp_keyboard_max_size = 152;

@interface SPKeyboardButton : UIControl <SPMovableControl>
@property(nonatomic, readonly) NSString *name;
- (instancetype)initWithName:(NSString *)name label:(NSString *)label usage:(unsigned)usage position:(CGPoint)position;
- (instancetype)initWithName:(NSString *)name label:(NSString *)label tapping:(NSArray<NSNumber *> *)usages
                    position:(CGPoint)position;
- (instancetype)initZoomWithName:(NSString *)name label:(NSString *)label position:(CGPoint)position;
- (void)layoutInRect:(CGRect)rect;
- (void)cancelInput;
- (void)syncWithEvent:(UIEvent *)event;
@end

@implementation SPKeyboardButton {
    NSString *_name, *_enabledKey, *_positionKey;
    unsigned _usage;
    NSArray<NSNumber *> *_tap;  // a tap key's usages, pressed in order and released in reverse; nil for a held key
    UIView *_face;
    UILabel *_label;
    UITouch *_touch;
    CGPoint _position, _defaultPosition, _fingerStart, _centerStart;
    CGRect _centers;
    BOOL _moving, _keyDown;
    BOOL _zoom, _zooming;      // Zoom: whether this is it, and whether this touch has scrolled
    NSString *_text;           // the label at rest (Zoom shows Move while it can be dragged)
    CGPoint _zoomLast;
    NSUInteger _holdGeneration;
}
// How long Zoom must be held still before it can be dragged, and how far a finger may wander meanwhile.
static const NSTimeInterval sp_zoom_move_hold = 0.5;
static const CGFloat sp_zoom_slop = 6;
- (instancetype)initWithName:(NSString *)name label:(NSString *)label usage:(unsigned)usage position:(CGPoint)position {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    _name = name; _usage = usage; _position = _defaultPosition = position;
    _enabledKey = [NSString stringWithFormat:@"sp_%@_enabled", name];
    _positionKey = [NSString stringWithFormat:@"sp_%@_position", name];
    self.hidden = YES;
    self.exclusiveTouch = NO;
    self.multipleTouchEnabled = NO;
    self.layer.zPosition = 1200;
    self.accessibilityIdentifier = [@"sp.key-" stringByAppendingString:name];
    self.isAccessibilityElement = YES;
    self.accessibilityLabel = usage == 0x2C ? @"Spacebar" : label;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    self.accessibilityHint = @"Hold to press this key. Drag to save a new position.";
    _face = [UIView new]; _face.userInteractionEnabled = NO;
    _face.layer.cornerRadius = 8; _face.layer.borderWidth = 1.5;
    [self addSubview:_face];
    _text = label;
    _label = [UILabel new]; _label.text = label; _label.textAlignment = NSTextAlignmentCenter;
    _label.adjustsFontSizeToFitWidth = YES; _label.minimumScaleFactor = 0.5;
    [_face addSubview:_label];
    [self setHighlighted:NO];
    return self;
}
- (instancetype)initWithName:(NSString *)name label:(NSString *)label tapping:(NSArray<NSNumber *> *)usages
                    position:(CGPoint)position {
    if (!(self = [self initWithName:name label:label usage:0 position:position])) return nil;
    _tap = [usages copy];
    self.accessibilityHint = @"Tap to press this key. Drag to save a new position.";
    return self;
}
- (instancetype)initZoomWithName:(NSString *)name label:(NSString *)label position:(CGPoint)position {
    if (!(self = [self initWithName:name label:label usage:0 position:position])) return nil;
    _zoom = YES;
    self.accessibilityHint = @"Swipe up to zoom in and down to zoom out. Hold still until it reads Move, then drag to save a new position.";
    return self;
}
- (NSString *)name { return _name; }
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    UIColor *gold = [UIColor colorWithRed:0.78 green:0.73 blue:0.59 alpha:1];
    // Faint at rest so the game shows through (the fill, behind the text, fainter than the outline);
    // solid while pressed, so a press is unmistakable.
    _face.backgroundColor = highlighted ? gold : [UIColor colorWithWhite:0.06 alpha:0.2];
    _face.layer.borderColor = [gold colorWithAlphaComponent:highlighted ? 1 : 0.35].CGColor;
    _label.textColor = highlighted ? [UIColor colorWithWhite:0.06 alpha:1] : gold;
    self.accessibilityValue = _face.accessibilityValue = highlighted ? @"Held" : @"Released";
}
- (void)releaseKey {
    if (_keyDown) sp_touch_key(_usage, NO);
    _keyDown = NO;
    [self setHighlighted:NO];
}
// A tap key's whole press, down then up, at once: the game reads them in order from its queue.
- (void)sendTap {
    for (NSNumber *u in _tap) sp_touch_key(u.unsignedIntValue, YES);
    for (NSNumber *u in _tap.reverseObjectEnumerator) sp_touch_key(u.unsignedIntValue, NO);
}
// One scroll-wheel step from Zoom's finger, shaped like a trackpad scroll (spevent.m's scroll:). AppKit's
// y is up, so a finger moving up (UIKit's y shrinking) is a positive delta: the wheel turned up, zoom in.
// phase: 1 began, 4 changed, 8 ended.
- (void)scrollBy:(CGFloat)dy phase:(NSUInteger)phase {
    SPEvent *e = sp_event(SPScrollWheel);
    e->scrollingDeltaY = -dy;
    e->deltaY = e->scrollingDeltaY / 10;
    e->precise = YES;
    e->phase = phase;
    sp_post(e);
}
- (void)endZoom {
    if (_zooming) [self scrollBy:0 phase:8];
    _zooming = NO;
    _holdGeneration++;
    _label.text = _text;
}
- (void)cancelInput {
    [self endZoom];
    [self releaseKey];
    _touch = nil;
    [self endMove];
}
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window) [self cancelInput];
}
- (void)layoutInRect:(CGRect)rect {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    id savedSize = [defaults objectForKey:sp_keyboard_size_key];
    double size = [savedSize isKindOfClass:NSNumber.class] ? [savedSize doubleValue] : sp_keyboard_default_size;
    if (!isfinite(size)) size = sp_keyboard_default_size;
    size = MAX(sp_keyboard_min_size, MIN(sp_keyboard_max_size, size));
    CGFloat outer = size;
    BOOL room = !CGRectIsNull(rect) && rect.size.width >= sp_keyboard_min_size + 16 && rect.size.height >= sp_keyboard_min_size + 16;
    if (room) outer = MIN(outer, MIN(rect.size.width, rect.size.height) - 16);
    CGRect centers = room ? CGRectInset(rect, outer / 2 + 8, outer / 2 + 8) : CGRectZero;
    // Held keys start hidden; tap keys start shown. Settings writes the key either way once toggled.
    id saved = [defaults objectForKey:_enabledKey];
    BOOL enabled = [saved isKindOfClass:NSNumber.class] ? [saved boolValue] : _tap != nil || _zoom;
    if (!enabled || !room || !CGRectEqualToRect(centers, _centers)) [self cancelInput];
    self.hidden = !enabled || !room;
    if (self.hidden) return;
    _centers = centers;
    if (!_moving && !_touch) {
        _position = _defaultPosition;
        id savedPosition = [defaults objectForKey:_positionKey];
        if ([savedPosition isKindOfClass:NSArray.class] && [savedPosition count] == 2 &&
            [savedPosition[0] isKindOfClass:NSNumber.class] && [savedPosition[1] isKindOfClass:NSNumber.class]) {
            double x = [savedPosition[0] doubleValue], y = [savedPosition[1] doubleValue];
            if (isfinite(x) && isfinite(y)) _position = CGPointMake(MAX(0, MIN(1, x)), MAX(0, MIN(1, y)));
        }
    }
    self.bounds = CGRectMake(0, 0, outer, outer);
    self.center = CGPointMake(centers.origin.x + centers.size.width * _position.x,
                             centers.origin.y + centers.size.height * _position.y);
    _face.frame = self.bounds;
    _label.frame = CGRectInset(_face.bounds, 4, 0);
    _label.font = [UIFont systemFontOfSize:round(outer * 0.27) weight:UIFontWeightSemibold];
}
- (void)syncWithEvent:(UIEvent *)event {
    if (self.hidden) return;
    for (UITouch *touch in event.allTouches) {
        if (touch.view != self) continue;
        NSSet *set = [NSSet setWithObject:touch];
        if (touch.phase == UITouchPhaseBegan) [self touchesBegan:set withEvent:event];
        else if (touch.phase == UITouchPhaseEnded) [self touchesEnded:set withEvent:event];
        else if (touch.phase == UITouchPhaseCancelled) [self touchesCancelled:set withEvent:event];
    }
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.hidden || _touch || _moving) return;
    for (UITouch *touch in touches) if (touch.type == UITouchTypeDirect || touch.type == UITouchTypePencil) {
        _touch = touch;
        _fingerStart = [touch locationInView:self.superview]; _centerStart = self.center;
        if (!_tap && !_zoom) { sp_touch_key(_usage, YES); _keyDown = YES; }
        [self setHighlighted:YES];
        if (_zoom) {
            _zoomLast = _fingerStart;
            NSUInteger generation = ++_holdGeneration;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(sp_zoom_move_hold * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (generation != self->_holdGeneration || !self->_touch || self->_zooming) return;
                self->_moving = YES;  // still and unscrolled: from here the finger drags the square
                self->_fingerStart = [self->_touch locationInView:self.superview]; self->_centerStart = self.center;
                self->_label.text = @"Move";
            });
        }
        break;
    }
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!_touch || ![touches containsObject:_touch]) return;
    CGPoint at = [_touch locationInView:self.superview];
    if (_zoom && !_moving) {
        if (!_zooming && hypot(at.x - _fingerStart.x, at.y - _fingerStart.y) < sp_zoom_slop) return;
        CGFloat dy = at.y - _zoomLast.y;
        _zoomLast = at;
        if (!_zooming) { _zooming = YES; _holdGeneration++; [self scrollBy:dy phase:1]; }
        else if (dy) [self scrollBy:dy phase:4];
        return;
    }
    if (!_moving && hypot(at.x - _fingerStart.x, at.y - _fingerStart.y) < 10) return;
    _moving = YES;  // measured from where the finger landed, so the square tracks it from the first point
    [self moveWithTouch:_touch];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (_touch && [touches containsObject:_touch]) {
        [self touchesMoved:touches withEvent:event];
        if (_tap && !_moving) [self sendTap];
        [self endZoom];
        [self releaseKey]; _touch = nil; [self endMove];
    }
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (_touch && [touches containsObject:_touch]) [self cancelInput];
}
// A drag keeps the press it started with until lift, as before: a held key stays down while the square
// moves, and a tap key, once dragged, sends nothing. beginMove is SPMovableControl's, for a move handle
// (none on a key now that Space is a square), and releases the key first as the handle did.
- (void)beginMove:(UITouch *)touch {
    [self releaseKey];
    _moving = YES;
    _fingerStart = [touch locationInView:self.superview]; _centerStart = self.center;
}
- (void)moveWithTouch:(UITouch *)touch {
    if (!_moving) return;
    CGPoint p = [touch locationInView:self.superview];
    self.center = CGPointMake(MAX(CGRectGetMinX(_centers), MIN(CGRectGetMaxX(_centers), _centerStart.x + p.x - _fingerStart.x)),
                              MAX(CGRectGetMinY(_centers), MIN(CGRectGetMaxY(_centers), _centerStart.y + p.y - _fingerStart.y)));
    _position = CGPointMake(_centers.size.width ? (self.center.x - _centers.origin.x) / _centers.size.width : 0,
                            _centers.size.height ? (self.center.y - _centers.origin.y) / _centers.size.height : 0);
}
- (void)endMove {
    if (!_moving) return;
    _moving = NO;
    [NSUserDefaults.standardUserDefaults setObject:@[@(_position.x), @(_position.y)] forKey:_positionKey];
}
@end
