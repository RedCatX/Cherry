module cherry.ui.controls.repeatbutton;

/*
 * A module constructor here is safe for the reason stackpanel.d's banner spells
 * out: the imports of this package run one way.
 */

import core.time : msecs;

import cherry.core.property;
import cherry.core.rtti;
import cherry.core.threading.timer : DispatcherTimer;
import cherry.core.value;
import cherry.platform : systemKeyRepeat;
import cherry.ui.controls.buttonbase;

/**
 * A button that goes on clicking for as long as it is held: the arrows of a
 * scroll bar, the plus and minus beside a number.
 *
 * It clicks as it is pressed, waits for `delay`, and then clicks every
 * `interval`.  Dragged off it stops clicking, and dragged back it goes on.
 *
 * The clicks come from the dispatcher, when it has nothing more urgent to do.
 * What each of them changed has been laid out and drawn before the next, so a
 * slow handler makes for fewer clicks and never for a queue of them.
 */
class RepeatButton : ButtonBase
{
    shared static this()
    {
        // The rate the user has set for the keyboard.  Holding a key down and
        // holding a button down are the same wish.
        immutable rate = systemKeyRepeat();

        PropertyMetadata delayMeta;
        delayMeta.defaultValue = Value(rate.delay);
        delayProperty = Property.register("delay",
            getRtti!int(), getRtti!RepeatButton(), delayMeta, &isUsableDelay);

        PropertyMetadata intervalMeta;
        intervalMeta.defaultValue = Value(rate.interval);
        intervalProperty = Property.register("interval",
            getRtti!int(), getRtti!RepeatButton(), intervalMeta, &isUsableInterval);

        PropertyMetadata modeMeta;
        modeMeta.defaultValue = Value(ClickMode.press);
        clickModeProperty.overrideMetadata(getRtti!RepeatButton(), modeMeta);
    }

    static immutable(Property) delayProperty;
    static immutable(Property) intervalProperty;

   /**
    * How long the button has to be held before it starts to repeat, in
    * milliseconds.  As long as a key, unless something else is said.
    */
    @property int delay() const
    {
        return getValue(delayProperty).get!int;
    }

    /// ditto
    @property void delay(int value)
    {
        setValue(delayProperty, Value(value));
    }

   /**
    * How long it is from one click to the next after that, in milliseconds.
    * Again as long as for a key.
    */
    @property int interval() const
    {
        return getValue(intervalProperty).get!int;
    }

    /// ditto
    @property void interval(int value)
    {
        setValue(intervalProperty, Value(value));
    }

protected:
    override void onHoldStarted()
    {
        super.onHoldStarted();

        if (_timer is null)
        {
            _timer = new DispatcherTimer;
            _timer.onTick ~= &repeat;
        }

        _timer.interval = delay.msecs;
        _timer.start();
    }

    override void onHoldEnded()
    {
        super.onHoldEnded();

        if (_timer !is null)
            _timer.stop();
    }

private:
    void repeat(DispatcherTimer timer)
    {
        // Already on its way when the button was let go.
        if (!timer.enabled)
            return;

        // Assigning it starts the wait anew, so only when it is another one.
        immutable wait = interval.msecs;
        if (timer.interval != wait)
            timer.interval = wait;

        if (isPressed)
            click();
    }

    static bool isUsableDelay(const Value value)
    {
        return value.get!int >= 0;
    }

    static bool isUsableInterval(const Value value)
    {
        return value.get!int > 0;
    }

    DispatcherTimer _timer;
}

version (unittest)
{
    import core.time : MonoTime;

    import cherry.core.threading.dispatcher : Dispatcher;
    import cherry.core.threading.testing : pump, withDispatcher;
    import cherry.platform.window : PlatformWindowHost;
    import cherry.ui.element;
    import cherry.ui.event;
    import cherry.ui.input;
    import cherry.ui.testing : makeWindow;

   /*
    * Runs a test with a window that is one big repeating button, on a
    * dispatcher that can be pumped.  It waits 30 ms and then clicks every 5.
    */
    private void withButton(
        scope void delegate(RepeatButton, PlatformWindowHost, shared(Dispatcher)) test)
    {
        withDispatcher((d, loop) {
            auto w = makeWindow();
            auto button = new RepeatButton;
            button.delay = 30;
            button.interval = 5;
            w.window.content = button;
            w.window.updateLayout();
            w.platform.host.onMouseMove(50, 20);
            test(button, w.platform.host, d);
        });
    }
}

unittest
{
    // Once at the press, once more after the delay, and then at the interval
    // until it is let go.
    withButton((button, input, d) {
        MonoTime[] clicks;

        button.onClick ~= (Element sender, RoutedEventArgs args) {
            clicks ~= MonoTime.currTime;
            if (clicks.length == 5)
            {
                input.onMouseUp(MouseButton.left, 50, 20);
                d.shutdown();
            }
        };

        input.onMouseDown(MouseButton.left, 50, 20);
        assert(clicks.length == 1);

        pump(d);

        assert(clicks.length == 5 && !button.isPressed);
        assert(clicks[1] - clicks[0] >= 30.msecs, "the delay comes first");
        assert(clicks[4] - clicks[1] >= 15.msecs);
        assert(!button._timer.enabled);
    });
}

unittest
{
    // Every way of letting go stops it: the mouse, Space, the focus leaving,
    // the button being disabled, and being taken out of the window.
    withButton((button, input, d) {
        void held(void delegate() press, void delegate() end)
        {
            press();
            assert(button.isPressed && button._timer.enabled);
            end();
            assert(!button.isPressed && !button._timer.enabled);
        }

        auto mouse = { input.onMouseDown(MouseButton.left, 50, 20); };
        auto space = { button.focus(); input.onKeyDown(Key.space, ModifierKeys.none, false); };

        held(mouse, { input.onMouseUp(MouseButton.left, 50, 20); });
        held(mouse, { input.onMouseCaptureLost(); });
        held(space, { input.onKeyUp(Key.space, ModifierKeys.none); });
        held(space, { button.unfocus(); });
        held(mouse, { button.enabled = false; });
        button.enabled = true;
        held(space, { button.detach(); });
    });
}

unittest
{
    // Dragged off, it goes on waiting and clicks nothing.
    withButton((button, input, d) {
        int clicks;
        button.onClick ~= (Element sender, RoutedEventArgs args) { ++clicks; };

        input.onMouseDown(MouseButton.left, 50, 20);
        input.onMouseLeave();
        assert(!button.isPressed && button._timer.enabled);

        button.repeat(button._timer);
        assert(clicks == 1);

        input.onMouseMove(50, 20);
        button.repeat(button._timer);
        assert(clicks == 2);

        // One that was on its way when the button was let go.
        input.onMouseUp(MouseButton.left, 50, 20);
        button.repeat(button._timer);
        assert(clicks == 2);
    });
}

unittest
{
    // A press that ends itself starts nothing.
    withButton((button, input, d) {
        button.onClick ~= (Element sender, RoutedEventArgs args) { button.enabled = false; };
        input.onMouseDown(MouseButton.left, 50, 20);
        assert(!button.isPressed && (button._timer is null || !button._timer.enabled));
    });
}

unittest
{
    import std.exception : assertThrown;

    // As fast as the keyboard unless told otherwise, and never at no interval.
    auto button = new RepeatButton;
    assert(button.clickMode == ClickMode.press);
    assert(button.delay == systemKeyRepeat().delay);
    assert(button.interval == systemKeyRepeat().interval);

    button.delay = 0;
    assertThrown(button.delay = -1);
    assertThrown(button.interval = 0);
}
