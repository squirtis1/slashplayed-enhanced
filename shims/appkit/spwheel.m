// The on-screen scroll wheel: a key square that sends mouse-wheel notches instead of a key. Dragging a
// finger up on it scrolls up (the camera zooms in; OpenMap's map zooms in), down scrolls down, one
// notch per sp_wheel_notch points, so it reads as a mouse wheel's clicks rather than a trackpad's
// pixels. Notches go where the pointer is, as a real wheel's do: the camera when the last tap was on
// the world, the map when it was on the map, so whatever the game binds to the wheel (camera zoom by
// default) needs no binding of its own. Since dragging is its input, it moves by a hold instead: rest
// a finger on it for sp_wheel_move_hold seconds, then drag (not while controls are locked). It's
// SPKeyboardButton's square, so it shares its size setting, saved position, and on/off switch
// (sp_wheel_enabled), and starts hidden like the held keys; it draws as a pill 2.5 times the keys' width
// tall, with a haptic tick per notch.
static const CGFloat sp_wheel_notch = 14;
static const NSTimeInterval sp_wheel_move_hold = 0.6;
// A pill sp_wheel_tall times the keys' width, for a longer stroke than a square gives: △ and ▽ at its
// ends, and grooves between them that roll with the finger, one groove per notch, as a wheel's do.
static const CGFloat sp_wheel_tall = 2.5;
static const int sp_wheel_grooves = 7;

@interface SPWheelControl : SPKeyboardButton
@end

@implementation SPWheelControl {
    UITouch *_wheelTouch;
    CGPoint _wheelStart;     // where the finger landed, for the hold's stillness
    CGFloat _wheelLast;      // y at the last notch sent
    BOOL _wheelMoving, _wheelScrolled;
    NSUInteger _wheelHoldGen;  // bumped per touch, so a stale hold timer does nothing
    UIView *_track;          // clips the grooves to the middle of the pill
    NSArray<UIView *> *_grooves;
    UILabel *_up, *_down;
    CGFloat _roll, _rollBase;  // the grooves' offset, following the finger, and where this touch began it
    UISelectionFeedbackGenerator *_tick;
}
- (instancetype)initWithPosition:(CGPoint)position {
    if (!(self = [super initWithName:@"wheel" label:@"" usage:0 position:position])) return nil;
    self.accessibilityLabel = @"Scroll wheel";
    self.accessibilityHint = @"Drag up to scroll up, down to scroll down. Hold, then drag, to move it.";
    UIColor *gold = [UIColor colorWithRed:0.78 green:0.73 blue:0.59 alpha:1];
    _track = [UIView new]; _track.userInteractionEnabled = NO; _track.clipsToBounds = YES;
    [self addSubview:_track];
    NSMutableArray *grooves = [NSMutableArray array];
    for (int i = 0; i < sp_wheel_grooves; i++) {
        UIView *g = [UIView new]; g.userInteractionEnabled = NO;
        g.backgroundColor = [gold colorWithAlphaComponent:0.45]; g.layer.cornerRadius = 1;
        [_track addSubview:g]; [grooves addObject:g];
    }
    _grooves = grooves;
    _up = [UILabel new]; _up.text = @"△"; _down = [UILabel new]; _down.text = @"▽";  // outlines, lighter than solid
    for (UILabel *l in @[_up, _down]) {
        l.textColor = gold; l.textAlignment = NSTextAlignmentCenter; l.userInteractionEnabled = NO;
        [self addSubview:l];
    }
    _tick = [UISelectionFeedbackGenerator new];
    return self;
}
- (void)layoutInRect:(CGRect)rect {
    [super layoutInRect:rect];
    if (self.hidden) return;
    // The square the keys share, stretched to a pill and kept on screen: the saved position is its
    // centre, so only the clamp needs the extra height.
    CGFloat w = self.bounds.size.width, h = round(w * sp_wheel_tall);
    h = MIN(h, MAX(w, rect.size.height - 16));
    CGPoint c = self.center;
    c.y = MAX(CGRectGetMinY(rect) + h / 2 + 8, MIN(CGRectGetMaxY(rect) - h / 2 - 8, c.y));
    self.bounds = CGRectMake(0, 0, w, h);
    self.center = c;
    for (UIView *v in self.subviews) if (v != _track && v != _up && v != _down) {
        v.frame = self.bounds;  // the key's face
        v.layer.cornerRadius = w / 2;
    }
    CGFloat arrow = w * 0.55;
    UIFont *font = [UIFont systemFontOfSize:round(w * 0.26) weight:UIFontWeightSemibold];
    _up.font = _down.font = font;
    _up.frame = CGRectMake(0, 2, w, arrow);
    _down.frame = CGRectMake(0, h - arrow - 2, w, arrow);
    _track.frame = CGRectMake(w * 0.22, arrow, w * 0.56, MAX(0, h - 2 * arrow));
    [self rollGrooves];
    [self bringSubviewToFront:_track]; [self bringSubviewToFront:_up]; [self bringSubviewToFront:_down];
}
- (void)rollGrooves {
    CGFloat span = _track.bounds.size.height, gap = sp_wheel_notch;
    CGFloat shift = fmod(_roll, gap); if (shift < 0) shift += gap;
    for (int i = 0; i < sp_wheel_grooves; i++) {
        CGFloat y = span / 2 + (i - sp_wheel_grooves / 2) * gap + shift - gap / 2;
        _grooves[i].frame = CGRectMake(0, y, _track.bounds.size.width, 2);
        // Fainter toward the ends, so the strip reads as a curved wheel turning.
        CGFloat edge = fabs(y - span / 2) / MAX(span / 2, 1);
        _grooves[i].alpha = MAX(0.15, 1 - edge);
    }
}
// One wheel notch at the pointer, as a mouse wheel sends it: whole lines, not precise pixels.
- (void)sendNotch:(int)direction {
    SPEvent *e = sp_event(SPScrollWheel);
    e->deltaY = e->scrollingDeltaY = direction;
    e->precise = NO;
    e->phase = 0;
    sp_post(e);
    [_tick selectionChanged];  // a click per notch, as a wheel's detents
    [_tick prepare];
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.hidden || _wheelTouch) return;
    for (UITouch *touch in touches) if (touch.type == UITouchTypeDirect || touch.type == UITouchTypePencil) {
        _wheelTouch = touch;
        _wheelStart = [touch locationInView:self.superview];
        _wheelLast = _wheelStart.y;
        _wheelMoving = _wheelScrolled = NO;
        _rollBase = _roll;
        [_tick prepare];
        [self setHighlighted:YES];
        NSUInteger gen = ++_wheelHoldGen;
        __weak SPWheelControl *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(sp_wheel_move_hold * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ [weakSelf holdFired:gen]; });
        break;
    }
}
- (void)holdFired:(NSUInteger)gen {
    if (gen != _wheelHoldGen || !_wheelTouch || _wheelScrolled || sp_controls_locked()) return;
    CGPoint at = [_wheelTouch locationInView:self.superview];
    if (hypot(at.x - _wheelStart.x, at.y - _wheelStart.y) >= 10) return;
    _wheelMoving = YES;
    [self beginMove:_wheelTouch];
    self.alpha = 0.6;  // the square lifts: it follows the finger now, and sends nothing
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!_wheelTouch || ![touches containsObject:_wheelTouch]) return;
    if (_wheelMoving) { [self moveWithTouch:_wheelTouch]; return; }
    CGFloat y = [_wheelTouch locationInView:self.superview].y;
    // UIKit's y grows downward: a finger moving up is a wheel turned up.
    while (_wheelLast - y >= sp_wheel_notch) { [self sendNotch:1]; _wheelLast -= sp_wheel_notch; _wheelScrolled = YES; }
    while (y - _wheelLast >= sp_wheel_notch) { [self sendNotch:-1]; _wheelLast += sp_wheel_notch; _wheelScrolled = YES; }
    _roll = _rollBase + (y - _wheelStart.y);  // the grooves stay under the finger
    [self rollGrooves];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!_wheelTouch || ![touches containsObject:_wheelTouch]) return;
    [self touchesMoved:touches withEvent:event];
    [self finishWheel];
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (_wheelTouch && [touches containsObject:_wheelTouch]) [self finishWheel];
}
- (void)finishWheel {
    _wheelHoldGen++;
    _wheelTouch = nil;
    if (_wheelMoving) { _wheelMoving = NO; [self endMove]; }
    self.alpha = 1;
    [self setHighlighted:NO];
}
// Pressed, the face turns solid gold: the grooves and arrows go dark on it, as the keys' labels do.
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    UIColor *ink = highlighted ? [UIColor colorWithWhite:0.06 alpha:1] : [UIColor colorWithRed:0.78 green:0.73 blue:0.59 alpha:1];
    _up.textColor = _down.textColor = ink;
    for (UIView *g in _grooves) g.backgroundColor = [ink colorWithAlphaComponent:highlighted ? 0.7 : 0.45];
}
- (void)cancelInput {
    if (_wheelTouch) [self finishWheel];
    [super cancelInput];
}
@end
