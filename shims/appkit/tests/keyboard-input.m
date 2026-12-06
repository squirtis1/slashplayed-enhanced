// Included by thumb-button.m; real input queue and the optional keyboard overlays.
static SPKeyboardButton *sp_test_keyboard_button(SPInputView *view, NSString *name) {
    for (UIView *child in view.subviews)
        if ([child isKindOfClass:SPKeyboardButton.class] && [((SPKeyboardButton *)child).name isEqual:name]) return (id)child;
    @throw [NSException exceptionWithName:@"Missing keyboard button" reason:name userInfo:nil];
}
static void sp_test_keyboard(SPInputView *view, SPThumbButton *thumb) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults removeObjectForKey:sp_keyboard_size_key];
    NSArray *names = @[@"ctrl", @"shift", @"alt", @"space"];
    unsigned usages[] = {0xE0, 0xE1, 0xE2, 0x2C};
    NSUInteger flags[] = {SPControl | SPDevLCtl, SPShift | SPDevLShift, SPOption | SPDevLAlt};
    for (NSString *name in names) {
        [defaults removeObjectForKey:[NSString stringWithFormat:@"sp_%@_enabled", name]];
        [defaults removeObjectForKey:[NSString stringWithFormat:@"sp_%@_position", name]];
    }
    [view setNeedsLayout]; [view layoutIfNeeded];
    for (NSString *name in names) {
        SPKeyboardButton *button = sp_test_keyboard_button(view, name);
        sp_test_check(button.hidden, @"Optional keyboard buttons start hidden.");
        [defaults setBool:YES forKey:[NSString stringWithFormat:@"sp_%@_enabled", name]];
    }
    [view setNeedsLayout]; [view layoutIfNeeded];
    for (NSUInteger i = 0; i < names.count; i++) {
        SPKeyboardButton *button = sp_test_keyboard_button(view, names[i]);
        [sp_events removeAllObjects];
        SPTestTouch *hold = sp_test_touch(button, button.center);
        SPTestEvent *event = sp_test_event(@[hold]);
        sp_test_send(hold, UITouchPhaseBegan, event);
        sp_test_check(!button.hidden && button.highlighted && sp_events.count == 1, @"A keyboard button presses its key without clicking the game.");
        SPEvent *down = sp_events.lastObject;
        sp_test_check(down->keyCode == sp_hid_to_mac[usages[i]], @"Each screen button maps to the intended Mac key.");
        sp_test_check(i == 3 ? down->type == SPKeyDown && [down->characters isEqual:@" "] : down->type == SPFlagsChanged && sp_mod_flags == flags[i],
                      @"Modifiers emit flagsChanged; Space emits a spacebar key-down.");
        sp_test_send(hold, UITouchPhaseEnded, event);
        sp_test_check(!button.highlighted && sp_mod_flags == 0 && sp_events.count == 2, @"Lifting releases each keyboard key exactly once.");
        sp_test_check(i != 3 || ((SPEvent *)sp_events.lastObject)->type == SPKeyUp, @"Space lift sends key-up.");

        // The same physical key and overlay may overlap in either order without a premature up.
        [sp_events removeAllObjects];
        sp_key_input(usages[i], @" ", @" ", YES, NO);
        hold = sp_test_touch(button, button.center); event = sp_test_event(@[hold]);
        sp_test_send(hold, UITouchPhaseBegan, event);
        sp_key_input(usages[i], @" ", @" ", NO, NO);
        sp_test_check(sp_events.count == 1 && (i == 3 || sp_mod_flags == flags[i]), @"A hardware release cannot release a key still held on screen.");
        sp_test_send(hold, UITouchPhaseEnded, event);
        sp_test_check(sp_events.count == 2 && sp_mod_flags == 0, @"The last source releases the shared key.");
        [sp_events removeAllObjects];
        hold = sp_test_touch(button, button.center); event = sp_test_event(@[hold]);
        sp_test_send(hold, UITouchPhaseBegan, event);
        sp_key_input(usages[i], @" ", @" ", YES, NO);
        sp_test_send(hold, UITouchPhaseCancelled, event);
        sp_test_check(sp_events.count == 1 && (i == 3 || sp_mod_flags == flags[i]), @"Cancelling a screen key preserves a physical hold.");
        sp_key_input(usages[i], @" ", @" ", NO, NO);
        sp_test_check(sp_events.count == 2 && sp_mod_flags == 0 && !sp_repeat_key, @"The hardware key-up clears the last hold and any Space repeat.");
    }

    SPKeyboardButton *ctrl = sp_test_keyboard_button(view, @"ctrl");
    SPKeyboardButton *shift = sp_test_keyboard_button(view, @"shift");
    SPKeyboardButton *alt = sp_test_keyboard_button(view, @"alt");
    SPKeyboardButton *space = sp_test_keyboard_button(view, @"space");
    [sp_events removeAllObjects];
    SPTestTouch *controlTouch = sp_test_touch(ctrl, ctrl.center), *shiftTouch = sp_test_touch(shift, shift.center);
    SPTestTouch *altTouch = sp_test_touch(alt, alt.center), *rTouch = sp_test_touch(thumb, thumb.center);
    SPTestTouch *pencil = sp_test_touch(view, CGPointMake(450, 200)); pencil.testType = UITouchTypePencil;
    SPTestEvent *event = sp_test_event(@[controlTouch, shiftTouch, altTouch, rTouch, pencil]);
    // Deliver the game before any overlay, as UIKit may do when contacts land together.
    sp_test_send(pencil, UITouchPhaseBegan, event);
    SPEvent *click = sp_events.lastObject;
    NSUInteger allFlags = SPControl | SPDevLCtl | SPShift | SPDevLShift | SPOption | SPDevLAlt;
    sp_test_check(click->type == SPRightMouseDown && click->modifierFlags == allFlags,
                  @"Simultaneous Ctrl+Shift+Alt+R modifies a Pencil click before overlay callbacks arrive.");
    sp_test_send(controlTouch, UITouchPhaseBegan, event); sp_test_send(shiftTouch, UITouchPhaseBegan, event);
    sp_test_send(altTouch, UITouchPhaseBegan, event); sp_test_send(rTouch, UITouchPhaseBegan, event);
    sp_test_send(pencil, UITouchPhaseEnded, event);
    SPTestTouch *spaceTouch = sp_test_touch(space, space.center);
    sp_test_send(spaceTouch, UITouchPhaseBegan, sp_test_event(@[spaceTouch]));
    sp_test_check(((SPEvent *)sp_events.lastObject)->type == SPKeyDown && ((SPEvent *)sp_events.lastObject)->modifierFlags == allFlags,
                  @"On-screen modifiers combine with Space.");
    sp_repeat_at = 0; sp_key_repeats();
    sp_test_check(((SPEvent *)sp_events.lastObject)->isARepeat, @"Holding Space uses normal keyboard repeat.");
    [view sp_suspend_touch:nil];
    sp_test_check(sp_mod_flags == 0 && sp_mouse_buttons == 0 && !sp_repeat_key && !space.highlighted,
                  @"App deactivation releases modifiers, Space, R, and repeat state.");
    [view sp_resume_touch:nil];

    [sp_events removeAllObjects];
    CGPoint initial = ctrl.center;
    controlTouch = sp_test_touch(ctrl, initial); event = sp_test_event(@[controlTouch]);
    sp_test_send(controlTouch, UITouchPhaseBegan, event);
    controlTouch.at = CGPointMake(initial.x + 90, initial.y - 100);
    sp_test_send(controlTouch, UITouchPhaseMoved, event); sp_test_send(controlTouch, UITouchPhaseEnded, event);
    sp_test_check(!CGPointEqualToPoint(ctrl.center, initial) && [defaults arrayForKey:@"sp_ctrl_position"].count == 2,
                  @"Modifier squares drag like R and save their own position.");
    CGPoint moved = ctrl.center;
    [view setNeedsLayout]; [view layoutIfNeeded];
    sp_test_check(CGPointEqualToPoint(ctrl.center, moved), @"Modifier layout restores its saved position.");

    controlTouch = sp_test_touch(ctrl, ctrl.center); event = sp_test_event(@[controlTouch]);
    sp_test_send(controlTouch, UITouchPhaseBegan, event);
    [defaults setBool:NO forKey:@"sp_ctrl_enabled"]; [view setNeedsLayout]; [view layoutIfNeeded];
    sp_test_check(ctrl.hidden && sp_mod_flags == 0, @"Disabling a held modifier releases it immediately.");
    sp_test_send(controlTouch, UITouchPhaseMoved, event);
    sp_test_check(sp_mod_flags == 0, @"A disabled key's stale touch cannot restore its modifier.");
    [defaults setBool:YES forKey:@"sp_ctrl_enabled"];
    [defaults setDouble:152 forKey:sp_keyboard_size_key]; [view setNeedsLayout]; [view layoutIfNeeded];
    sp_test_check(ctrl.bounds.size.width == 152 && space.bounds.size.width == 152, @"The shared size setting scales every key.");
    [defaults removeObjectForKey:sp_keyboard_size_key]; [view setNeedsLayout]; [view layoutIfNeeded];
}

// Space as a plain square like the modifiers, and the tap keys: Menu (Esc) and Layout (Ctrl+Shift+Alt+F12).
static void sp_test_keyboard_taps(SPInputView *view) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    for (NSString *name in @[@"menu", @"layout", @"space"]) {
        [defaults removeObjectForKey:[NSString stringWithFormat:@"sp_%@_enabled", name]];
        [defaults removeObjectForKey:[NSString stringWithFormat:@"sp_%@_position", name]];
    }
    [view setNeedsLayout]; [view layoutIfNeeded];
    SPKeyboardButton *menu = sp_test_keyboard_button(view, @"menu"), *layout = sp_test_keyboard_button(view, @"layout");
    SPKeyboardButton *space = sp_test_keyboard_button(view, @"space");
    sp_test_check(!menu.hidden && !layout.hidden && space.hidden, @"Tap keys start shown; held keys start hidden.");
    sp_test_check(menu.bounds.size.width == 44, @"Keyboard keys default to the phone-sized 44 points.");

    [sp_events removeAllObjects];
    SPTestTouch *tap = sp_test_touch(menu, menu.center); SPTestEvent *event = sp_test_event(@[tap]);
    sp_test_send(tap, UITouchPhaseBegan, event);
    sp_test_check(menu.highlighted && sp_events.count == 0, @"A tap key lights up but sends nothing until lift.");
    sp_test_send(tap, UITouchPhaseEnded, event);
    sp_test_check(sp_events.count == 2 && ((SPEvent *)sp_events.firstObject)->type == SPKeyDown &&
                  ((SPEvent *)sp_events.firstObject)->keyCode == sp_hid_to_mac[0x29] &&
                  ((SPEvent *)sp_events.lastObject)->type == SPKeyUp && !menu.highlighted,
                  @"Tapping Menu sends one Esc press and release.");

    [sp_events removeAllObjects];
    CGPoint initial = menu.center;
    tap = sp_test_touch(menu, initial); event = sp_test_event(@[tap]);
    sp_test_send(tap, UITouchPhaseBegan, event);
    tap.at = CGPointMake(initial.x - 80, initial.y + 90);
    sp_test_send(tap, UITouchPhaseMoved, event); sp_test_send(tap, UITouchPhaseEnded, event);
    sp_test_check(sp_events.count == 0 && !CGPointEqualToPoint(menu.center, initial) &&
                  [defaults arrayForKey:@"sp_menu_position"].count == 2,
                  @"Dragging Menu moves and saves it without sending Esc.");

    [sp_events removeAllObjects];
    tap = sp_test_touch(layout, layout.center); event = sp_test_event(@[tap]);
    sp_test_send(tap, UITouchPhaseBegan, event); sp_test_send(tap, UITouchPhaseEnded, event);
    SPEvent *f12 = nil;
    for (SPEvent *e in sp_events) if (e->type == SPKeyDown) f12 = e;
    NSUInteger all = SPControl | SPShift | SPOption;
    sp_test_check(f12 && f12->keyCode == sp_hid_to_mac[0x45] && (f12->modifierFlags & all) == all,
                  @"Tapping Layout sends F12 with Ctrl, Shift, and Alt held.");
    sp_test_check(sp_events.count == 8 && sp_mod_flags == 0, @"Layout releases F12 and every modifier it pressed.");

    [defaults setBool:YES forKey:@"sp_space_enabled"]; [view setNeedsLayout]; [view layoutIfNeeded];
    sp_test_check(space.bounds.size.width == menu.bounds.size.width, @"Space is the same square as the other keys.");
    [sp_events removeAllObjects];
    initial = space.center;
    SPTestTouch *drag = sp_test_touch(space, initial); event = sp_test_event(@[drag]);
    sp_test_send(drag, UITouchPhaseBegan, event);
    sp_test_check(sp_events.count == 1 && ((SPEvent *)sp_events.lastObject)->type == SPKeyDown, @"Space presses at once.");
    drag.at = CGPointMake(initial.x - 120, initial.y - 90);
    sp_test_send(drag, UITouchPhaseMoved, event); sp_test_send(drag, UITouchPhaseEnded, event);
    sp_test_check(!CGPointEqualToPoint(space.center, initial) && [defaults arrayForKey:@"sp_space_position"].count == 2 &&
                  ((SPEvent *)sp_events.lastObject)->type == SPKeyUp && !sp_repeat_key,
                  @"Space drags like the modifiers, saves its spot, and releases on lift.");

    [defaults removeObjectForKey:@"sp_zoom_enabled"]; [view setNeedsLayout]; [view layoutIfNeeded];
    SPKeyboardButton *zoom = sp_test_keyboard_button(view, @"zoom");
    sp_test_check(!zoom.hidden, @"Zoom starts shown.");
    [sp_events removeAllObjects];
    initial = zoom.center;
    SPTestTouch *swipe = sp_test_touch(zoom, initial); event = sp_test_event(@[swipe]);
    sp_test_send(swipe, UITouchPhaseBegan, event);
    sp_test_check(sp_events.count == 0, @"Touching Zoom sends nothing by itself.");
    for (int step = 1; step <= 3; step++) { swipe.at = CGPointMake(initial.x, initial.y - 20 * step); sp_test_send(swipe, UITouchPhaseMoved, event); }
    sp_test_send(swipe, UITouchPhaseEnded, event);
    BOOL upward = sp_events.count >= 3;
    for (SPEvent *e in sp_events) upward = upward && e->type == SPScrollWheel && e->scrollingDeltaY >= 0;
    sp_test_check(upward && ((SPEvent *)sp_events.firstObject)->phase == 1 && ((SPEvent *)sp_events.lastObject)->phase == 8 &&
                  CGPointEqualToPoint(zoom.center, initial),
                  @"Swiping up on Zoom scrolls the wheel up (zoom in) in one gesture, and Zoom stays put.");
    [sp_events removeAllObjects];
    swipe = sp_test_touch(zoom, initial); event = sp_test_event(@[swipe]);
    sp_test_send(swipe, UITouchPhaseBegan, event);
    swipe.at = CGPointMake(initial.x, initial.y + 40); sp_test_send(swipe, UITouchPhaseMoved, event);
    sp_test_send(swipe, UITouchPhaseEnded, event);
    sp_test_check(sp_events.count >= 2 && ((SPEvent *)sp_events.firstObject)->scrollingDeltaY < 0, @"Swiping down on Zoom zooms out.");

    [defaults setDouble:152 forKey:sp_keyboard_size_key]; [view setNeedsLayout]; [view layoutIfNeeded];
    sp_test_check(space.bounds.size.width == 152 && layout.bounds.size.width == 152, @"The shared size setting scales every key.");
    [defaults removeObjectForKey:sp_keyboard_size_key];
    for (NSString *name in @[@"ctrl", @"shift", @"alt", @"space", @"menu", @"layout", @"zoom"]) {
        [defaults removeObjectForKey:[NSString stringWithFormat:@"sp_%@_position", name]];
        [defaults setBool:NO forKey:[NSString stringWithFormat:@"sp_%@_enabled", name]];
    }
    [view setNeedsLayout]; [view layoutIfNeeded];
}
