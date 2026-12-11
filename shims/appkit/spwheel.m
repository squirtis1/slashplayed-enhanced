// The on-screen scroll wheel: a key square that sends mouse-wheel notches instead of a key. Dragging a
// finger up on it scrolls up (the camera zooms in; OpenMap's map zooms in), down scrolls down, one
// notch per sp_wheel_notch points, so it reads as a mouse wheel's clicks rather than a trackpad's
// pixels. Notches go where the pointer is, as a real wheel's do: the camera when the last tap was on
// the world, the map when it was on the map, so whatever the game binds to the wheel (camera zoom by
// default) needs no binding of its own. Since dragging is its input, it moves by a hold instead: rest
// a finger on it for sp_wheel_move_hold seconds, then drag (not while controls are locked). It's
// SPKeyboardButton's square, so it shares its size setting, saved position, and on/off switch
// (sp_wheel_enabled), and starts hidden like the held keys.
static const CGFloat sp_wheel_notch = 14;
static const NSTimeInterval sp_wheel_move_hold = 0.6;

@interface SPWheelControl : SPKeyboardButton
@end

@implementation SPWheelControl {
    UITouch *_wheelTouch;
    CGPoint _wheelStart;     // where the finger landed, for the hold's stillness
    CGFloat _wheelLast;      // y at the last notch sent
    BOOL _wheelMoving, _wheelScrolled;
    NSUInteger _wheelHoldGen;  // bumped per touch, so a stale hold timer does nothing
}
- (instancetype)initWithPosition:(CGPoint)position {
    if (!(self = [super initWithName:@"wheel" label:@"Wheel" usage:0 position:position])) return nil;
    self.accessibilityLabel = @"Scroll wheel";
    self.accessibilityHint = @"Drag up to scroll up, down to scroll down. Hold, then drag, to move it.";
    return self;
}
// One wheel notch at the pointer, as a mouse wheel sends it: whole lines, not precise pixels.
- (void)sendNotch:(int)direction {
    SPEvent *e = sp_event(SPScrollWheel);
    e->deltaY = e->scrollingDeltaY = direction;
    e->precise = NO;
    e->phase = 0;
    sp_post(e);
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.hidden || _wheelTouch) return;
    for (UITouch *touch in touches) if (touch.type == UITouchTypeDirect || touch.type == UITouchTypePencil) {
        _wheelTouch = touch;
        _wheelStart = [touch locationInView:self.superview];
        _wheelLast = _wheelStart.y;
        _wheelMoving = _wheelScrolled = NO;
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
- (void)cancelInput {
    if (_wheelTouch) [self finishWheel];
    [super cancelInput];
}
@end
