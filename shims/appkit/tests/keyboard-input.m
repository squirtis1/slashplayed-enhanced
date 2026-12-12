// Included by thumb-button.m; real input queue and the optional keyboard overlays.
static SPKeyboardButton *sp_test_keyboard_button(SPInputView *view, NSString *name) {
    for (UIView *child in view.subviews)
        if ([child isKindOfClass:SPKeyboardButton.class] && [((SPKeyboardButton *)child).name isEqual:name]) return (id)child;
    @throw [NSException exceptionWithName:@"Missing keyboard button" reason:name userInfo:nil];
}
static void sp_test_keyboard(SPInputView *view, SPThumbButton *thumb) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults removeObjectForKey:sp_keyboard_size_key];
    // The first three are modifiers (flagsChanged); Space and Tab, from index 3, are typed keys.
    NSArray *names = @[@"ctrl", @"shift", @"alt", @"space", @"tab"];
    unsigned usages[] = {0xE0, 0xE1, 0xE2, 0x2C, 0x2B};
    NSArray *typed = @[@"", @"", @"", @" ", @"\t"];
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
        sp_test_check(i >= 3 ? down->type == SPKeyDown && [down->characters isEqual:typed[i]] : down->type == SPFlagsChanged && sp_mod_flags == flags[i],
                      @"Modifiers emit flagsChanged; Space and Tab emit their key-downs.");
        sp_test_send(hold, UITouchPhaseEnded, event);
        sp_test_check(!button.highlighted && sp_mod_flags == 0 && sp_events.count == 2, @"Lifting releases each keyboard key exactly once.");
        sp_test_check(i < 3 || ((SPEvent *)sp_events.lastObject)->type == SPKeyUp, @"Space and Tab lifts send key-ups.");

        // The same physical key and overlay may overlap in either order without a premature up.
        [sp_events removeAllObjects];
        sp_key_input(usages[i], @" ", @" ", YES, NO);
        hold = sp_test_touch(button, button.center); event = sp_test_event(@[hold]);
        sp_test_send(hold, UITouchPhaseBegan, event);
        sp_key_input(usages[i], @" ", @" ", NO, NO);
        sp_test_check(sp_events.count == 1 && (i >= 3 || sp_mod_flags == flags[i]), @"A hardware release cannot release a key still held on screen.");
        sp_test_send(hold, UITouchPhaseEnded, event);
        sp_test_check(sp_events.count == 2 && sp_mod_flags == 0, @"The last source releases the shared key.");
        [sp_events removeAllObjects];
        hold = sp_test_touch(button, button.center); event = sp_test_event(@[hold]);
        sp_test_send(hold, UITouchPhaseBegan, event);
        sp_key_input(usages[i], @" ", @" ", YES, NO);
        sp_test_send(hold, UITouchPhaseCancelled, event);
        sp_test_check(sp_events.count == 1 && (i >= 3 || sp_mod_flags == flags[i]), @"Cancelling a screen key preserves a physical hold.");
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

    [defaults setBool:YES forKey:@"sp_controls_locked"];
    [sp_events removeAllObjects];
    initial = space.center;
    drag = sp_test_touch(space, initial); event = sp_test_event(@[drag]);
    sp_test_send(drag, UITouchPhaseBegan, event);
    drag.at = CGPointMake(initial.x - 120, initial.y - 90);
    sp_test_send(drag, UITouchPhaseMoved, event); sp_test_send(drag, UITouchPhaseEnded, event);
    sp_test_check(CGPointEqualToPoint(space.center, initial) && sp_events.count == 2 &&
                  ((SPEvent *)sp_events.firstObject)->type == SPKeyDown && ((SPEvent *)sp_events.lastObject)->type == SPKeyUp,
                  @"Locked, a sliding thumb doesn't move Space, and Space still presses and releases.");
    [defaults removeObjectForKey:@"sp_controls_locked"];

    // Chat: the key opens the composer; a line goes out as Enter, its keys (Shift where the US layout
    // needs it), and Enter.
    [defaults removeObjectForKey:@"sp_chat_enabled"]; [view setNeedsLayout]; [view layoutIfNeeded];
    SPKeyboardButton *chat = sp_test_keyboard_button(view, @"chat");
    sp_test_check(!chat.hidden, @"Chat starts shown.");
    tap = sp_test_touch(chat, chat.center); event = sp_test_event(@[tap]);
    sp_test_send(tap, UITouchPhaseBegan, event); sp_test_send(tap, UITouchPhaseEnded, event);
    sp_test_check(sp_chat_composer.superview == view, @"Tapping Chat opens the composer over the game.");
    // The quick row: phrases go into the field after what's typed. (A /command chip sends after a
    // delay, which would land in later tests' events, so only its presence is checked.)
    UIButton *(^chip)(NSString *) = ^UIButton *(NSString *name) {
        for (UIView *v in sp_chat_composer.subviews)
            if ([v.accessibilityIdentifier isEqualToString:@"sp.chat-quick"])
                for (UIView *c in v.subviews)
                    if ([c.accessibilityIdentifier isEqualToString:[@"sp.chat-" stringByAppendingString:name]])
                        return (UIButton *)c;
        return nil;
    };
    void (^press)(NSString *) = ^(NSString *name) { [chip(name) sendActionsForControlEvents:UIControlEventTouchUpInside]; };
    sp_test_check(chip(@"quick-/sit") && chip(@"quick-/sleep") && chip(@"quick-gg") && chip(@"quick-gei") &&
                  chip(@"channel-/p") && chip(@"channel-/g"), @"The quick row has channels, commands, and phrases.");
    [sp_chat_composer layoutIfNeeded];
    UIButton *first = chip(@"channel-/s"), *last = chip(@"quick-heals");
    sp_test_check(first.frame.origin.y == 0 && last.frame.origin.y > first.frame.origin.y &&
                  CGRectGetMaxX(last.frame) <= sp_chat_composer.bounds.size.width &&
                  CGRectGetMaxY(last.superview.frame) <= sp_chat_composer.bounds.size.height,
                  @"The quick picks wrap downward inside the bar instead of scrolling sideways.");
    press(@"quick-gg"); press(@"quick-ty");
    sp_test_check([sp_chat_composer.field.text isEqualToString:@"gg ty"] && sp_chat_composer.superview == view,
                  @"Phrase chips add to the line, spaced, and leave the bar open.");
    press(@"channel-/p");
    sp_test_check([sp_chat_composer.field.text isEqualToString:@"/p gg ty"], @"A channel goes at the front of the line.");
    press(@"channel-/g");
    sp_test_check([sp_chat_composer.field.text isEqualToString:@"/g gg ty"], @"Another channel replaces it.");
    sp_chat_composer.field.text = @"/w Name hi"; press(@"channel-/w");
    sp_test_check([sp_chat_composer.field.text isEqualToString:@"/w Name hi"], @"The same channel keeps a whisper's name.");
    press(@"channel-/p");
    sp_test_check([sp_chat_composer.field.text isEqualToString:@"/p hi"], @"Leaving a whisper drops its name too.");
    [sp_chat_composer close];
    sp_test_check(!sp_chat_composer.superview && sp_chat_composer.field.text.length == 0, @"The composer closes.");
    [sp_events removeAllObjects];
    sp_chat_send(@"Hi /", 0);
    NSMutableArray<SPEvent *> *downs = [NSMutableArray array];
    for (SPEvent *e in sp_events) if (e->type == SPKeyDown) [downs addObject:e];
    BOOL shifted = NO;
    for (SPEvent *e in sp_events)
        if (e->type == SPKeyDown && [e->characters isEqualToString:@"H"]) shifted = (e->modifierFlags & SPShift) != 0;
    sp_test_check(downs.count == 6 && downs.firstObject->keyCode == sp_hid_to_mac[0x28] &&
                  downs[1]->keyCode == sp_hid_to_mac[0x0B] && shifted &&
                  downs[3]->keyCode == sp_hid_to_mac[0x2C] && downs[4]->keyCode == sp_hid_to_mac[0x38] &&
                  [downs[4]->characters isEqualToString:@"/"] && downs.lastObject->keyCode == sp_hid_to_mac[0x28],
                  @"A chat line is Enter, its keys with Shift for capitals, and Enter.");
    sp_test_check(sp_mod_flags == 0 && !sp_repeat_key, @"Chat leaves no key or modifier held.");
    [sp_events removeAllObjects];
    sp_chat_paste();
    sp_test_check(sp_events.count >= 3 && ((SPEvent *)sp_events[1])->keyCode == sp_hid_to_mac[0x19] &&
                  (((SPEvent *)sp_events[1])->modifierFlags & SPCommand) && sp_mod_flags == 0,
                  @"Paste is Cmd+V to the game.");

    [defaults setDouble:152 forKey:sp_keyboard_size_key]; [view setNeedsLayout]; [view layoutIfNeeded];
    sp_test_check(space.bounds.size.width == 152 && layout.bounds.size.width == 152, @"The shared size setting scales every key.");
    [defaults setDouble:10 forKey:sp_keyboard_size_key]; [view setNeedsLayout]; [view layoutIfNeeded];
    sp_test_check(space.bounds.size.width == 22, @"Keys shrink to 22 points, half the default, and no smaller.");
    [defaults removeObjectForKey:sp_keyboard_size_key];

    // The scroll wheel: hidden until enabled; a drag sends whole wheel notches at the pointer, up for up,
    // and leaves the square where it is.
    [defaults removeObjectForKey:@"sp_wheel_enabled"]; [defaults removeObjectForKey:@"sp_wheel_position"];
    [view setNeedsLayout]; [view layoutIfNeeded];
    SPKeyboardButton *wheel = sp_test_keyboard_button(view, @"wheel");
    sp_test_check(wheel && wheel.hidden, @"The scroll wheel starts hidden.");
    [defaults setBool:YES forKey:@"sp_wheel_enabled"]; [view setNeedsLayout]; [view layoutIfNeeded];
    sp_test_check(!wheel.hidden && wheel.bounds.size.width == 44 && wheel.bounds.size.height == 110,
                  @"The scroll wheel shows once enabled, as a pill 2.5 times the keys' width tall.");
    [sp_events removeAllObjects];
    initial = wheel.center;
    SPTestTouch *roll = sp_test_touch(wheel, initial); event = sp_test_event(@[roll]);
    sp_test_send(roll, UITouchPhaseBegan, event);
    roll.at = CGPointMake(initial.x, initial.y - 30);
    sp_test_send(roll, UITouchPhaseMoved, event);
    NSUInteger ups = 0;
    for (SPEvent *e in sp_events) if (e->type == SPScrollWheel && e->deltaY == 1 && !e->precise) ups++;
    sp_test_check(ups == 2 && sp_events.count == 2, @"Dragging up 30 points sends two upward wheel notches.");
    roll.at = CGPointMake(initial.x, initial.y + 15);
    sp_test_send(roll, UITouchPhaseMoved, event); sp_test_send(roll, UITouchPhaseEnded, event);
    NSUInteger downs = 0;
    for (SPEvent *e in sp_events) if (e->type == SPScrollWheel && e->deltaY == -1) downs++;
    sp_test_check(downs == 3 && CGPointEqualToPoint(wheel.center, initial) && !wheel.highlighted,
                  @"Dragging back down sends downward notches, and scrolling never moves the wheel.");

    for (NSString *name in @[@"ctrl", @"shift", @"alt", @"tab", @"space", @"menu", @"layout", @"chat", @"wheel"]) {
        [defaults removeObjectForKey:[NSString stringWithFormat:@"sp_%@_position", name]];
        [defaults setBool:NO forKey:[NSString stringWithFormat:@"sp_%@_enabled", name]];
    }
    [view setNeedsLayout]; [view layoutIfNeeded];
}
