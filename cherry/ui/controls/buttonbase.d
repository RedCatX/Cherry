module cherry.ui.controls.buttonbase;

/*
 * A module constructor here is safe for the reason stackpanel.d's banner spells
 * out: the imports of this package run one way.
 */

import cherry.core.multicast : event;
import cherry.core.property;
import cherry.core.rtti;
import cherry.core.value;
import cherry.ui.controls.content;
import cherry.ui.element;
import cherry.ui.event;
import cherry.ui.input;

/// What it takes to click a button.
enum ClickMode
{
    /// Letting go of it, with the pointer still on it.  Until then the press
    /// can be taken back.
    release,

    /// Pressing it.
    press,

    /// Bringing the pointer over it, with nothing pressed.  Such a button is
    /// for the mouse alone: the keyboard has nothing to hover with.
    hover
}

/**
 * Something to press, whatever it does when it is pressed.
 *
 * The behaviour is the whole of it: press, drag off, drag back, release, and
 * the click that follows.  What it looks like is Control's business today and a
 * template's tomorrow, which is the separation WPF draws between a button and
 * the chrome its theme wraps around one.
 *
 * **One thing holds it at a time**: the mouse, the Space key, or in
 * ClickMode.hover the pointer.  Whoever came first holds it until it lets go,
 * and what the others do meanwhile changes nothing.  isPressed is not the same:
 * a button dragged off is still held, and no longer pressed.
 *
 * **The behaviour is class handling**: it overrides Element's handleMouseXxx
 * hooks rather than subscribing to its own events, so that none of it stands in
 * the queue the code using a button subscribes to.  Nothing here can be
 * unsubscribed, reordered, or run at a moment that depends on when somebody
 * else happened to subscribe.
 *
 * **It marks MouseDown and MouseUp as handled**, because a press on a button is
 * not also a press on whatever the button sits in -- and that still has a
 * consequence worth knowing.  A handled event skips the handlers after it on
 * the same element, and the class tier runs before all of them, so a handler
 * added to a button's MouseDown does not run at all unless it was added with
 * handledEventsToo.  WPF's ButtonBase behaves the same way and answers it the
 * same way: watch IsPressed and IsMouseOver, or use Click.  Both are
 * properties, so both report through onPropertyChanged, and a style can have a
 * state for either.
 *
 * **The keyboard works the way Windows does**, which is not the way the mouse
 * does: Space presses on the way down and clicks on the way up, so it can be
 * taken back by pressing another key or moving the focus away before letting
 * go; Enter clicks immediately, and a held Enter clicks again on every repeat,
 * exactly as a native button and WPF's both do.  One that has no use for Enter
 * says so in takesEnter, and it goes to the default button of the window.
 */
abstract class ButtonBase : ContentControl
{
    shared static this()
    {
        // Written by the press logic and by nothing else, so it takes a key.
        // No affectsRender: an appearance that depends on it says so itself,
        // which for now is this class asking for a repaint when it changes.
        PropertyMetadata pressedMeta;
        pressedMeta.defaultValue = Value(false);

        isPressedKey = Property.registerReadOnly("isPressed",
            getRtti!bool(), getRtti!ButtonBase(), pressedMeta);

        PropertyMetadata modeMeta;
        modeMeta.defaultValue = Value(ClickMode.release);
        modeMeta.onPropertyChanged ~= &clickModeChanged;

        clickModeProperty = Property.register("clickMode",
            getRtti!ClickMode(), getRtti!ButtonBase(), modeMeta);

        // What is on a button sits in the middle of it, whatever it is.
        PropertyMetadata acrossMeta;
        acrossMeta.defaultValue = Value(HorizontalAlignment.center);
        horizontalContentAlignmentProperty.overrideMetadata(getRtti!ButtonBase(), acrossMeta);

        PropertyMetadata downMeta;
        downMeta.defaultValue = Value(VerticalAlignment.center);
        verticalContentAlignmentProperty.overrideMetadata(getRtti!ButtonBase(), downMeta);

        clickEvent = RoutedEvent.register("onClick", RoutingStrategy.bubble, getRtti!ButtonBase());
    }

    static immutable(Property) clickModeProperty;
    static immutable(RoutedEvent) clickEvent;

   /**
    * Whether the button is being held down.
    *
    * True from the press until the release, and false again the moment the
    * pointer leaves -- so a button dragged off goes back to looking untouched
    * while still holding the pointer, and lights up again if the pointer
    * returns.  That is what tells somebody mid-press that letting go now will
    * do nothing.
    */
    static @property immutable(Property) isPressedProperty() pure nothrow
    {
        return isPressedKey.property;
    }

    /// ditto
    @property bool isPressed() const
    {
        return getValue(isPressedProperty).get!bool;
    }

    /// What it takes to click the button; see ClickMode.
    @property ClickMode clickMode() const
    {
        return getValue(clickModeProperty).get!ClickMode;
    }

    /// ditto
    @property void clickMode(ClickMode value)
    {
        setValue(clickModeProperty, Value(value));
    }

   /**
    * Raised when the button is clicked: with the mouse as clickMode has it, or
    * with the keyboard.
    *
    * Bubbling, so a window can listen once for a panel full of buttons and read
    * args.source to learn which was pressed.
    */
    @event @property auto onClick()
    {
        return routedAccessor(this, clickEvent);
    }

    /// Enter clicks a button that has the keyboard, default or not.
    override @property bool takesEnter() const
    {
        return clickMode != ClickMode.hover;
    }

protected:
   /**
    * What a click does, which here is telling whoever listens.  A button that
    * does something of its own when it is clicked overrides this.
    */
    void click()
    {
        raiseEvent(new RoutedEventArgs(clickEvent));
    }

   /**
    * Called when something has taken hold of the button, and when it has let go
    * again, whether that came to a click or not.  In between the button may be
    * dragged off and back, which is what isPressed tells.
    *
    * A click that comes with the press has been made by then.  If it ended the
    * hold, only the second of the two is called.
    */
    void onHoldStarted()
    {
    }

    /// ditto
    void onHoldEnded()
    {
    }

    override void handleMouseDown(RoutedEventArgs args)
    {
        super.handleMouseDown(args);

        if (!isLeftButton(args) || clickMode == ClickMode.hover)
            return;

        // Claimed: a press on a button is not also a press on whatever the
        // button happens to be sitting in.
        args.handled = true;

        // The press has just taken the keyboard from somebody, and a field that
        // checks itself as it is left may have disabled this button.
        if (isEnabled && _heldBy == Holder.nobody)
            hold(Holder.mouse);
    }

    override void handleMouseUp(RoutedEventArgs args)
    {
        super.handleMouseUp(args);

        if (!isLeftButton(args))
            return;

        if (_heldBy == Holder.mouse)
            finish();
        else if (clickMode == ClickMode.hover)
            return;

        args.handled = true;
    }

    override void handleMouseMove(RoutedEventArgs args)
    {
        super.handleMouseMove(args);

        // Only while holding the pointer, and then only to follow it: pressed
        // means "the pointer is down and still on me", and isMouseOver keeps
        // saying where it really is even under a capture.
        if (_heldBy == Holder.mouse)
            setPressed(isMouseOver);
    }

    override void handleMouseEnter(RoutedEventArgs args)
    {
        super.handleMouseEnter(args);

        if (_heldBy == Holder.mouse)
            setPressed(true);
        else if (_heldBy == Holder.nobody && clickMode == ClickMode.hover)
            hold(Holder.pointer);

        // The appearance depends on the pointer being over it, pressed or not.
        invalidateVisual();
    }

    override void handleMouseLeave(RoutedEventArgs args)
    {
        super.handleMouseLeave(args);

        if (_heldBy == Holder.mouse)
            setPressed(false);
        else if (_heldBy == Holder.pointer)
            letGo();

        invalidateVisual();
    }

    override void handleMouseCaptureLost(RoutedEventArgs args)
    {
        super.handleMouseCaptureLost(args);

        // The system takes the pointer away for reasons of its own -- a task
        // switch, a menu, another window.  Without this the button would be
        // left looking pressed with nothing able to release it.
        if (args.originalSource is this && _heldBy == Holder.mouse)
            letGo();
    }

    override void handleKeyDown(RoutedEventArgs args)
    {
        super.handleKeyDown(args);

        // Only a key meant for the button: what is typed into something inside
        // it comes past here as well.
        auto pressed = cast(KeyEventArgs) args;
        if (pressed is null || args.originalSource !is this || clickMode == ClickMode.hover)
            return;

        // Space holds the button down and clicks on the way up, so somebody who
        // changed their mind can move the focus away before letting go.  That
        // is the keyboard's version of dragging the pointer off, and it is why
        // the two keys are not the same key with different names.
        if (pressed.key == Key.space)
        {
            // Alt+Space opens the menu of the window, and Alt+Ctrl+Space does
            // not.
            if ((pressed.modifiers & (ModifierKeys.alt | ModifierKeys.control)) == ModifierKeys.alt)
                return;

            args.handled = true;

            // A repeat is a key that went down before this and for somebody
            // else, or the one that is holding the button already.
            if (_heldBy == Holder.nobody && !pressed.isRepeat)
                hold(Holder.space);

            return;
        }

        immutable isEnter = pressed.key == Key.enter && takesEnter;

        // Any other key takes the press back, the way dragging off does.
        if (_heldBy == Holder.space || isEnter)
            letGo();

        // Enter acts at once, and again on every repeat while it is held.  Both
        // a native button and WPF's do this, and it is what makes holding Enter
        // on a spin button work.
        if (isEnter)
        {
            args.handled = true;
            click();
        }
    }

    override void handleKeyUp(RoutedEventArgs args)
    {
        super.handleKeyUp(args);

        auto released = cast(KeyEventArgs) args;
        if (released is null || released.key != Key.space || _heldBy != Holder.space)
            return;

        args.handled = true;
        finish();
    }

    override void handleLostFocus(RoutedEventArgs args)
    {
        super.handleLostFocus(args);

        // The keyboard's mouseCaptureLost.  A button held down with Space and
        // then Tabbed away from never sees the key come back up -- that event
        // goes to whatever has the keyboard now -- so this is the only thing
        // that can undo the press.  One held by the mouse is the mouse's to
        // finish.
        if (args.originalSource is this && _heldBy == Holder.space)
            letGo();
    }

private:
    /// Who is holding the button.
    enum Holder { nobody, mouse, space, pointer }

    void hold(Holder by)
    {
        _heldBy = by;

        if (by == Holder.mouse)
        {
            // What makes the rest of this work: without it a release anywhere
            // else goes to whatever is under the pointer and this button stays
            // pressed for good.  So no capture, no press.
            captureMouse();
            if (!isMouseCaptured)
            {
                _heldBy = Holder.nobody;
                return;
            }
        }

        setPressed(true);

        if (clickMode != ClickMode.release)
        {
            // The release of a press that failed may never get here.
            scope (failure) letGo();
            click();
        }

        if (_heldBy == by)
            onHoldStarted();
    }

   /*
    * The hold ends the way it was meant to, and that is a click if the button
    * waits for one.
    */
    void finish()
    {
        immutable clicked = isPressed && clickMode == ClickMode.release;

        // Let go first, and unconditionally.  Every way out of a press has to
        // give the pointer back, and a handler of Click that opens a modal
        // dialog must not do it while this button still holds the mouse.
        letGo();

        if (clicked)
            click();
    }

    /// The hold ends, and that is all.
    void letGo()
    {
        immutable by = _heldBy;
        if (by == Holder.nobody)
            return;

        // Forgotten first: giving the mouse back comes round to here again.
        _heldBy = Holder.nobody;

        if (by == Holder.mouse)
            releaseMouseCapture();

        setPressed(false);
        onHoldEnded();
    }

    void setPressed(bool value)
    {
        if (isPressed == value)
            return;

        setValue(isPressedKey, Value(value));

        // IsPressed carries no affectsRender, deliberately -- see its
        // registration.  The control that changes appearance says so, and this
        // is it saying so.
        invalidateVisual();
    }

    /// A button only the pointer can click has no part in what Enter does.
    static void clickModeChanged(const(Object) obj, const(Value) oldValue, const(Value) newValue)
    {
        if (auto button = cast(ButtonBase) cast() obj)
            button.root.settleInputAsRoot(button);
    }

    static bool isLeftButton(RoutedEventArgs args)
    {
        auto mouse = cast(MouseEventArgs) args;
        return mouse !is null && mouse.button == MouseButton.left;
    }

    static immutable(ReadOnlyPropertyKey) isPressedKey;

    Holder _heldBy;
}

version (unittest)
{
    import cherry.platform.window : PlatformWindowHost;
    import cherry.ui.testing : makeWindow, TestWindow;

   /// The least there is to a button, counting its clicks.
    private static class Plain : ButtonBase
    {
        int clicks;

        protected override void click()
        {
            ++clicks;
            super.click();
        }
    }

   /*
    * A window with two of them, 100 by 40 each: (50, 20) is on the first and
    * (50, 60) on the second.
    */
    private struct Bench
    {
        TestWindow window;
        TestContainer host;
        Plain first;
        Plain second;

        @property PlatformWindowHost input() { return window.platform.host; }

        void press(int y = 20)
        {
            input.onMouseMove(50, y);
            input.onMouseDown(MouseButton.left, 50, y);
        }

        void release(int y = 20)
        {
            input.onMouseMove(50, y);
            input.onMouseUp(MouseButton.left, 50, y);
        }

        void down(Key key, ModifierKeys modifiers = ModifierKeys.none)
        {
            input.onKeyDown(key, modifiers, false);
        }

        void up(Key key)
        {
            input.onKeyUp(key, ModifierKeys.none);
        }
    }

    private Bench bench(ClickMode mode)
    {
        import cherry.platform.render : Thickness;

        auto b = Bench(makeWindow(), new TestContainer, new Plain, new Plain);

        foreach (i, button; [b.first, b.second])
        {
            button.width = 100;
            button.height = 40;
            button.margin = Thickness(0, i * 40, 0, 0);
            button.horizontalAlignment = HorizontalAlignment.left;
            button.verticalAlignment = VerticalAlignment.top;
            button.clickMode = mode;
            b.host.children.add(button);
        }

        b.window.window.content = b.host;
        b.window.window.updateLayout();
        return b;
    }
}

unittest
{
    // Clicked by the press: once, at the moment it goes down, and what happens
    // to the mouse after that adds nothing.
    auto b = bench(ClickMode.press);

    b.press();
    assert(b.first.clicks == 1 && b.first.isPressed);

    b.input.onMouseMove(50, 60);
    assert(!b.first.isPressed);
    b.input.onMouseMove(50, 20);
    assert(b.first.isPressed && b.first.clicks == 1, "coming back is not another press");

    b.release();
    assert(b.first.clicks == 1 && !b.first.isPressed);
    assert(!b.window.platform.mouseCaptured);

    // Space the same, and holding it down is still one press.
    b.first.focus();
    b.down(Key.space);
    assert(b.first.clicks == 2 && b.first.isPressed);
    b.input.onKeyDown(Key.space, ModifierKeys.none, true);
    assert(b.first.clicks == 2);
    b.up(Key.space);
    assert(b.first.clicks == 2 && !b.first.isPressed);
}

unittest
{
    // Clicked by the pointer coming over it.  Nothing has to be pressed, and
    // pressing does nothing, with the mouse or with the keyboard.
    auto b = bench(ClickMode.hover);

    b.input.onMouseMove(50, 20);
    assert(b.first.clicks == 1 && b.first.isPressed);
    b.input.onMouseMove(60, 25);
    b.press();
    b.release();
    assert(b.first.clicks == 1);

    b.input.onMouseMove(50, 60);
    assert(!b.first.isPressed && b.second.isPressed && b.second.clicks == 1);

    b.second.focus();
    b.down(Key.space);
    b.up(Key.space);
    b.down(Key.enter);
    assert(b.second.clicks == 1);

    b.input.onMouseLeave();
    assert(!b.second.isPressed);
}

unittest
{
    // One thing at a time.  With Space holding the button the mouse neither
    // clicks it nor lets it go, and the other way round.
    auto b = bench(ClickMode.release);

    b.first.focus();
    b.down(Key.space);
    b.press();
    b.release();
    assert(b.first.isPressed && b.first.clicks == 0);
    b.up(Key.space);
    assert(b.first.clicks == 1);

    b.press();
    b.down(Key.space);
    b.up(Key.space);
    assert(b.first.isPressed && b.first.clicks == 1);
    b.release();
    assert(b.first.clicks == 2);
}

unittest
{
    // What takes a press with Space back: any other key.  Enter goes on to do
    // what it does.
    auto b = bench(ClickMode.release);
    b.first.focus();

    b.down(Key.space);
    b.down(Key.a);
    assert(!b.first.isPressed);
    b.up(Key.space);
    assert(b.first.clicks == 0);

    b.down(Key.space);
    b.down(Key.enter);
    assert(!b.first.isPressed && b.first.clicks == 1);
    b.up(Key.space);
    assert(b.first.clicks == 1);

    // Alt+Space belongs to the window, whose menu would leave the button held.
    assert(!b.input.onKeyDown(Key.space, ModifierKeys.alt, false));
    assert(!b.first.isPressed);
}

unittest
{
    // A Space that was already down when the button got the keyboard is not a
    // press of this button.
    auto b = bench(ClickMode.press);
    b.first.onClick ~= (Element sender, RoutedEventArgs args) { b.second.focus(); };

    b.first.focus();
    b.down(Key.space);
    assert(b.first.clicks == 1 && !b.first.isPressed && b.second.isFocused);

    b.input.onKeyDown(Key.space, ModifierKeys.none, true);
    assert(b.second.clicks == 0 && !b.second.isPressed);
}

unittest
{
    // A key meant for something inside the button is not meant for the button.
    auto b = bench(ClickMode.release);

    auto field = new Element;
    field.focusable = true;
    b.first.content = field;
    b.window.window.updateLayout();

    field.focus();
    b.down(Key.space);
    b.up(Key.space);
    b.down(Key.enter);
    assert(b.first.clicks == 0 && !b.first.isPressed);
}

unittest
{
    // A click on the press may take the button away or fail, and the mouse is
    // given back all the same.
    import std.exception : assertThrown;

    auto b = bench(ClickMode.press);

    b.first.onClick ~= (Element sender, RoutedEventArgs args) { b.host.children.remove(b.first); };
    b.press();
    assert(b.first.clicks == 1 && !b.first.isPressed);
    assert(!b.window.platform.mouseCaptured);

    b.second.onClick ~= (Element sender, RoutedEventArgs args) { throw new Exception("no"); };
    assertThrown(b.press(60));
    assert(!b.second.isPressed && !b.window.platform.mouseCaptured);
}
