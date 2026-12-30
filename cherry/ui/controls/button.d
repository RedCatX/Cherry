module cherry.ui.controls.button;

/*
 * A module constructor here is safe for the reason stackpanel.d's banner spells
 * out: the imports of this package run one way.
 */

import cherry.core.property;
import cherry.core.rtti;
import cherry.core.value;
import cherry.platform.render : Thickness;
import cherry.ui.controls.buttonbase;
import cherry.ui.controls.textblock;
import cherry.ui.element;
import cherry.ui.event;
import cherry.ui.input;

/**
 * The button of a form: a thing with words on it that is pressed to get
 * something done.
 *
 * How it is pressed is ButtonBase's.  What is here is the label and the part a
 * button plays in its window, where one of them answers to Enter and one to
 * Escape.
 *
 * **The label is its content**, until it is given another.  Button builds a
 * TextBlock in its constructor and pushes Text into it; Control already measures
 * and arranges what is inside the padding, so nothing here overrides either.
 * Assigning `content` puts something else on the button -- a picture, a panel
 * with both -- and takes the label off; `text` keeps what it says, but nothing
 * shows it any more.  Turning a text into a label only when there is one to show
 * is what a ContentPresenter will do.
 */
class Button : ButtonBase
{
    shared static this()
    {
        // The text goes into the label, so the label's own measure is what
        // invalidates layout -- nothing to declare here beyond the push.
        PropertyMetadata textMeta;
        textMeta.defaultValue = Value("");
        textMeta.onPropertyChanged ~= &textChanged;

        textProperty = Property.register("text",
            getRtti!string(), getRtti!Button(), textMeta);

        // Neither changes how the button looks or how big it is.  A theme that
        // wants to mark the one Enter will press looks at isDefaulted, which
        // the window keeps, and the window has to hear of a change.
        PropertyMetadata actionMeta;
        actionMeta.defaultValue = Value(false);
        actionMeta.onPropertyChanged ~= &actionChanged;

        isDefaultProperty = Property.register("isDefault",
            getRtti!bool(), getRtti!Button(), actionMeta);
        isCancelProperty = Property.register("isCancel",
            getRtti!bool(), getRtti!Button(), actionMeta);

        // The room around the label.  A default and not an assignment in the
        // constructor: an assigned value is the program's, and no style could
        // change it.
        PropertyMetadata paddingMeta;
        paddingMeta.defaultValue = Value(Thickness(12, 5));

        paddingProperty.overrideMetadata(getRtti!Button(), paddingMeta);
    }

    static immutable(Property) textProperty;
    static immutable(Property) isDefaultProperty;
    static immutable(Property) isCancelProperty;

   /**
    * Whether Enter presses this button from anywhere in the window, and
    * whether Escape does.
    *
    * "From anywhere" means from wherever the keyboard is, once whatever has it
    * has declined the key -- a text field that wants Enter for itself keeps it,
    * and this never hears about it.  A focused button is pressed by Enter
    * whether or not it is the default one, so the default button of a window
    * that has the keyboard on another button does not also fire.
    *
    * One of each per window: there are no focus scopes, so the first one the
    * tree offers in document order is the one that answers.
    */
    @property bool isDefault() const
    {
        return getValue(isDefaultProperty).get!bool;
    }

    /// ditto
    @property void isDefault(bool value)
    {
        setValue(isDefaultProperty, Value(value));
    }

    /// ditto
    @property bool isCancel() const
    {
        return getValue(isCancelProperty).get!bool;
    }

    /// ditto
    @property void isCancel(bool value)
    {
        setValue(isCancelProperty, Value(value));
    }

   /**
    * How the window finds this button when nothing claimed an Enter or an
    * Escape.  See Element for why it asks rather than being told.
    */
    override @property bool isDefaultAction() const
    {
        return isDefault && clickMode != ClickMode.hover;
    }

    /// ditto
    override @property bool isCancelAction() const
    {
        return isCancel && clickMode != ClickMode.hover;
    }

    /// The words on it, for as long as its content is the label they go into.
    @property string text() const
    {
        return getValue(textProperty).get!string;
    }

    /// ditto
    @property void text(string value)
    {
        setValue(textProperty, Value(value));
    }

    this()
    {
        _label = new TextBlock;
        content = _label;
    }

protected:
    override void handleKeyDown(RoutedEventArgs args)
    {
        super.handleKeyDown(args);

        auto pressed = cast(KeyEventArgs) args;
        if (pressed is null || args.originalSource !is this)
            return;

        // Only when this is the cancel button -- otherwise Escape on a focused
        // button would press it, which is the one thing somebody pressing
        // Escape certainly did not mean.
        if (pressed.key == Key.escape && isCancelAction)
        {
            args.handled = true;
            click();
        }
    }

private:
    static void actionChanged(const(Object) obj, const(Value) oldValue, const(Value) newValue)
    {
        if (auto button = cast(Button) cast() obj)
            button.root.settleInputAsRoot(button);
    }

   /*
    * Pushes the text into the label, the way Window pushes its title to the
    * platform: the property is the thing that can be bound and styled, the
    * label is where it ends up.
    */
    static void textChanged(const(Object) obj, const(Value) oldValue, const(Value) newValue)
    {
        auto button = cast(Button) cast() obj;
        if (button is null || button._label is null)
            return;

        button._label.text = newValue.get!string;
    }

    TextBlock _label;
}

version (unittest)
{
    import cherry.platform.render : Rect, Size;
    import cherry.platform.window : PlatformWindow, PlatformWindowHost;
    import cherry.ui.controls.content : ContentControl;
    import cherry.ui.testing : makeWindow, TestWindow;

   /*
    * A window with one button pinned to the top left, laid out and ready to be
    * pressed at coordinates a test can name.
    *
    * The button is 100 by 40 at the origin, so (50, 20) is on it and (300, 200)
    * is nowhere near.
    */
    private struct Bench
    {
        TestWindow window;
        TestContainer host;
        Button button;

        alias button this;
    }

    private Bench bench()
    {
        auto w = makeWindow();

        auto button = new Button;
        button.text = "Press";
        button.width = 100;
        button.height = 40;
        button.horizontalAlignment = HorizontalAlignment.left;
        button.verticalAlignment = VerticalAlignment.top;

        // In a container, so that a test can put another one beside it.
        auto host = new TestContainer;
        host.children.add(button);

        w.window.content = host;
        w.window.updateLayout();

        return Bench(w, host, button);
    }
}

unittest
{
    // The text goes into the label, and the label is what the layout measures.
    auto b = bench();

    auto label = cast(TextBlock) b.button.content;
    assert(label !is null && label.text == "Press", "the label the caller did not add");

    b.button.text = "Other";
    assert(label.text == "Other", "the property pushes, the label holds");
}

unittest
{
    // Something else on the button instead of the label, and it is pressed all
    // the same -- with the pointer on what is inside it.
    auto b = bench();

    auto picture = new Element;
    picture.width = 30;
    picture.height = 20;
    b.button.content = picture;
    b.window.window.updateLayout();

    assert(b.button.childCount == 1 && picture.parent is b.button);
    assert(picture.arrangedRect == Rect(35, 10, 30, 20), "in the middle, where the label was");

    b.button.text = "Unseen";
    assert(b.button.text == "Unseen" && b.button.content is picture);

    int clicks;
    b.button.onClick ~= (Element sender, RoutedEventArgs args) { ++clicks; };

    b.window.platform.host.onMouseMove(50, 20);
    assert(picture.isMouseOver);
    b.window.platform.host.onMouseDown(MouseButton.left, 50, 20);
    assert(b.button.isFocused && b.button.isPressed);
    b.window.platform.host.onMouseUp(MouseButton.left, 50, 20);
    assert(clicks == 1);
}

unittest
{
    // The ordinary press: down on it, up on it, one click -- and the pointer is
    // taken and given back exactly once.
    auto b = bench();

    int clicks;
    Element clickedOn;
    b.button.onClick ~= (Element sender, RoutedEventArgs args) {
        ++clicks;
        clickedOn = args.source;
    };

    b.window.platform.host.onMouseMove(50, 20);
    b.window.platform.host.onMouseDown(MouseButton.left, 50, 20);

    assert(b.button.isPressed);
    assert(b.button.isMouseCaptured);
    assert(b.window.platform.captures == 1);
    assert(clicks == 0, "a press is not a click");

    b.window.platform.host.onMouseUp(MouseButton.left, 50, 20);

    assert(clicks == 1);
    assert(clickedOn is b.button, "and the args name which button it was");
    assert(!b.button.isPressed);
    assert(!b.button.isMouseCaptured);
    assert(b.window.platform.releases == 1);
}

unittest
{
    // Pressed, dragged off, released elsewhere: no click, and the pointer is
    // handed back all the same.
    auto b = bench();

    int clicks;
    b.button.onClick ~= (Element sender, RoutedEventArgs args) { ++clicks; };

    b.window.platform.host.onMouseMove(50, 20);
    b.window.platform.host.onMouseDown(MouseButton.left, 50, 20);
    assert(b.button.isPressed);

    // Off the button.  It still holds the pointer, so it still hears the move.
    b.window.platform.host.onMouseMove(300, 200);
    assert(!b.button.isPressed, "letting go here would do nothing, and it says so");
    assert(b.button.isMouseCaptured, "but it is still the one being dragged");

    // Back on, and it arms again.
    b.window.platform.host.onMouseMove(60, 25);
    assert(b.button.isPressed);

    // Off again, and release out there.
    b.window.platform.host.onMouseMove(300, 200);
    b.window.platform.host.onMouseUp(MouseButton.left, 300, 200);

    assert(clicks == 0, "released somewhere else, so nothing happened");
    assert(!b.button.isMouseCaptured);
    assert(b.window.platform.releases == 1, "and the pointer was still given back");
}

unittest
{
    // The system takes the pointer away mid-press -- a task switch, a menu.
    // The button must not be left looking held.
    auto b = bench();

    int clicks;
    b.button.onClick ~= (Element sender, RoutedEventArgs args) { ++clicks; };

    b.window.platform.host.onMouseMove(50, 20);
    b.window.platform.host.onMouseDown(MouseButton.left, 50, 20);
    assert(b.button.isPressed);

    b.window.platform.host.onMouseCaptureLost();

    assert(!b.button.isPressed);
    assert(!b.button.isMouseCaptured);
    assert(clicks == 0);
}

unittest
{
    // Only the left button presses it, and a press is claimed so that whatever
    // the button sits in does not treat it as a press of its own.
    auto b = bench();

    b.window.platform.host.onMouseDown(MouseButton.right, 50, 20);
    assert(!b.button.isPressed);
    assert(!b.button.isMouseCaptured);

    int windowHeard;
    b.window.window.onMouseDown ~= (Element sender, RoutedEventArgs args) { ++windowHeard; };

    b.window.platform.host.onMouseDown(MouseButton.left, 50, 20);
    assert(b.button.isPressed);
    assert(windowHeard == 0, "claimed on the way up");
}

unittest
{
    // What an appearance has to hang off, and why it cannot be the mouse
    // events: the button class-handles those and marks them handled, and the
    // class tier runs before the queue, so a handler on the same element never
    // runs at all.  IsPressed and IsMouseOver report through onPropertyChanged
    // instead, and they report every change.
    static class Watcher : Button
    {
        string[] seen;

        protected override void propertyChangedInternal(immutable(Property) property,
                                                  ref immutable(PropertyMetadata) metadata,
                                                  const(Value) oldValue,
                                                  const(Value) newValue)
        {
            super.propertyChangedInternal(property, metadata, oldValue, newValue);

            if (property is Button.isPressedProperty)
                seen ~= newValue.get!bool ? "pressed" : "released";
            else if (property is Element.isMouseOverProperty)
                seen ~= newValue.get!bool ? "over" : "out";
        }
    }

    auto w = makeWindow();

    auto button = new Watcher;
    button.width = 100;
    button.height = 40;
    button.horizontalAlignment = HorizontalAlignment.left;
    button.verticalAlignment = VerticalAlignment.top;
    w.window.content = button;
    w.window.updateLayout();

    int afterwards;
    button.onMouseDown ~= (Element sender, RoutedEventArgs args) { ++afterwards; };

    w.platform.host.onMouseMove(50, 20);
    w.platform.host.onMouseDown(MouseButton.left, 50, 20);
    w.platform.host.onMouseMove(300, 200);
    w.platform.host.onMouseMove(50, 20);
    w.platform.host.onMouseUp(MouseButton.left, 50, 20);

    assert(button.seen == ["over", "pressed", "out", "released", "over", "pressed", "released"],
           "every crossing and every press, in the order they happened");

    assert(afterwards == 0,
           "and the handler on the button never saw the press -- "
           ~ "which is why an appearance must not be hung off these events");
}

unittest
{
    // Where the button's behaviour actually lives now: not in the queue.
    //
    // A handler asking for handled events too runs, and finds the press already
    // dealt with -- press taken, pointer captured, event claimed -- before it
    // was ever given a turn.  That is the class tier: the control does not
    // queue up behind the code using it, and does not make that code wait
    // behind the control either.
    auto b = bench();

    bool ran;
    bool alreadyHandled;
    bool alreadyPressed;

    b.button.addEventHandler(mouseDownEvent,
        (Element sender, RoutedEventArgs args) {
            ran = true;
            alreadyHandled = args.handled;
            alreadyPressed = (cast(Button) sender).isPressed;
        }, true);

    b.window.platform.host.onMouseMove(50, 20);
    b.window.platform.host.onMouseDown(MouseButton.left, 50, 20);

    assert(ran, "handledEventsToo is the way in");
    assert(alreadyHandled, "and it arrives after the button has claimed the press");
    assert(alreadyPressed);
}

unittest
{
    // Click bubbles, so one handler on the window serves a panel of buttons.
    auto b = bench();

    Element heard;
    b.window.window.addEventHandler(Button.clickEvent,
        (Element sender, RoutedEventArgs args) { heard = args.source; });

    b.window.platform.host.onMouseMove(50, 20);
    b.window.platform.host.onMouseDown(MouseButton.left, 50, 20);
    b.window.platform.host.onMouseUp(MouseButton.left, 50, 20);

    assert(heard is b.button);
}

unittest
{
    // Space holds the button and clicks when it comes back up.
    auto b = bench();
    b.button.focus();

    int clicks;
    b.button.onClick ~= (Element sender, RoutedEventArgs args) { ++clicks; };

    b.window.platform.host.onKeyDown(Key.space, ModifierKeys.none, false);

    assert(b.button.isPressed, "held, and looking it");
    assert(clicks == 0, "a press is not a click");

    // Holding it changes nothing: the press is already on.
    b.window.platform.host.onKeyDown(Key.space, ModifierKeys.none, true);
    assert(b.button.isPressed && clicks == 0);

    b.window.platform.host.onKeyUp(Key.space, ModifierKeys.none);

    assert(clicks == 1);
    assert(!b.button.isPressed);
}

unittest
{
    // Enter acts at once, and again on every repeat -- a native button and
    // WPF's both do this.
    auto b = bench();
    b.button.focus();

    int clicks;
    b.button.onClick ~= (Element sender, RoutedEventArgs args) { ++clicks; };

    b.window.platform.host.onKeyDown(Key.enter, ModifierKeys.none, false);
    assert(clicks == 1);
    assert(!b.button.isPressed, "Enter does not hold it down, it presses it");

    b.window.platform.host.onKeyDown(Key.enter, ModifierKeys.none, true);
    assert(clicks == 2);

    b.window.platform.host.onKeyUp(Key.enter, ModifierKeys.none);
    assert(clicks == 2, "and the release adds nothing");
}

unittest
{
    // The keyboard's version of dragging off: Space down, focus away, and
    // nothing happened.  The button never sees the key come up -- by then the
    // keyboard is somewhere else -- so losing the focus is what undoes it.
    auto b = bench();

    auto other = new Button;
    b.host.children.add(other);
    b.window.window.updateLayout();

    b.button.focus();

    int clicks;
    b.button.onClick ~= (Element sender, RoutedEventArgs args) { ++clicks; };

    b.window.platform.host.onKeyDown(Key.space, ModifierKeys.none, false);
    assert(b.button.isPressed);

    other.focus();

    assert(!b.button.isPressed, "let go of it, and say so");
    assert(clicks == 0);

    // The key comes up at the other button, which was never pressed.
    b.window.platform.host.onKeyUp(Key.space, ModifierKeys.none);
    assert(clicks == 0, "nothing happened, which is what was asked for");
}

unittest
{
    // A key the button has no use for is left alone, so it goes on up and the
    // platform still gets its turn.
    auto b = bench();
    b.button.focus();

    assert(!b.window.platform.host.onKeyDown(Key.f4, ModifierKeys.alt, false));
    assert(b.window.platform.host.onKeyDown(Key.space, ModifierKeys.none, false),
           "but the ones it presses on are claimed");
}

unittest
{
    // Clicking a button puts the keyboard on it, which is Control's doing and
    // reaches Button through the super call at the top of its own hook.
    auto b = bench();

    assert(!b.button.isFocused);

    b.window.platform.host.onMouseMove(50, 20);
    b.window.platform.host.onMouseDown(MouseButton.left, 50, 20);

    assert(b.button.isFocused);
    assert(b.button.isPressed, "and the press still happened");
}

unittest
{
    // Enter reaches the default button from wherever the keyboard is.
    auto b = bench();
    b.button.isDefault = true;

    auto elsewhere = new Button;
    b.host.children.add(elsewhere);
    b.window.window.updateLayout();

    int clicks;
    b.button.onClick ~= (Element sender, RoutedEventArgs args) { ++clicks; };

    int otherClicks;
    elsewhere.onClick ~= (Element sender, RoutedEventArgs args) { ++otherClicks; };

    // Nothing focused at all: the key starts at the window and is passed on.
    assert(b.window.platform.host.onKeyDown(Key.enter, ModifierKeys.none, false));
    assert(clicks == 1);

    // The keyboard on another button: that one takes Enter for itself, and the
    // default button does not also fire.
    elsewhere.focus();
    b.window.platform.host.onKeyDown(Key.enter, ModifierKeys.none, false);

    assert(otherClicks == 1);
    assert(clicks == 1, "a focused button is pressed by Enter, default or not");
}

unittest
{
    // Escape reaches the cancel button, and only the cancel button.
    auto b = bench();

    auto cancel = new Button;
    cancel.isCancel = true;
    b.host.children.add(cancel);
    b.window.window.updateLayout();

    int cancelled;
    cancel.onClick ~= (Element sender, RoutedEventArgs args) { ++cancelled; };

    int pressed;
    b.button.onClick ~= (Element sender, RoutedEventArgs args) { ++pressed; };

    // Even with the keyboard on an ordinary button, which does not treat
    // Escape as a press of itself.
    b.button.focus();
    assert(b.window.platform.host.onKeyDown(Key.escape, ModifierKeys.none, false));

    assert(cancelled == 1);
    assert(pressed == 0, "Escape on a button is not a press of it");
}

unittest
{
    // Something that answers yes and then does nothing with the key must not
    // send it round again.
    static class Deaf : Button
    {
        override @property bool isDefaultAction() const { return true; }

        protected override void handleKeyDown(RoutedEventArgs args)
        {
            // Deliberately not calling super: it claims nothing and leaves the
            // event to carry on bubbling, which is the loop worth proving does
            // not happen.
        }
    }

    auto w = makeWindow();
    auto deaf = new Deaf;
    w.window.content = deaf;
    w.window.updateLayout();

    assert(!w.platform.host.onKeyDown(Key.enter, ModifierKeys.none, false),
           "nobody handled it, and the window did not try forever");
}

unittest
{
    // With no default button, Enter is left for the platform.
    auto b = bench();

    assert(!b.window.platform.host.onKeyDown(Key.enter, ModifierKeys.none, false));
    assert(!b.window.platform.host.onKeyDown(Key.escape, ModifierKeys.none, false));
}

unittest
{
    // Buttons inside a panel are found by everything that looks for them
    // through the window: the Tab key, Enter and the mouse.
    import cherry.ui.controls.stackpanel : StackPanel;

    auto w = makeWindow();
    auto panel = new StackPanel;
    auto first = new Button;
    auto second = new Button;

    first.height = 40;
    second.height = 40;
    second.isDefault = true;

    panel.children.add(first);
    panel.children.add(second);
    w.window.content = panel;
    w.window.updateLayout();

    int clicks;
    second.onClick ~= (Element sender, RoutedEventArgs args) { ++clicks; };

    w.platform.host.onKeyDown(Key.enter, ModifierKeys.none, false);
    assert(clicks == 1);

    w.platform.host.onKeyDown(Key.tab, ModifierKeys.none, false);
    assert(first.isFocused);
    w.platform.host.onKeyDown(Key.tab, ModifierKeys.none, false);
    assert(second.isFocused);

    w.platform.host.onMouseMove(20, 60);
    assert(second.isMouseOver && !first.isMouseOver);
}

unittest
{
    // The padding is a default, so there is nothing of the program's for a
    // style to be covered by, and clearing an assigned one brings it back.
    auto button = new Button;

    assert(button.padding == Thickness(12, 5));
    assert(!button.hasLocalValue(Button.paddingProperty));

    button.padding = Thickness(1);
    button.clearValue(Button.paddingProperty);
    assert(button.padding == Thickness(12, 5));

    assert((new ContentControl).padding == Thickness.init, "a button's, not every control's");
}

unittest
{
    // A disabled button is not pressed by anything, and one that is disabled
    // while it is held is let go of without a click.
    auto b = bench();
    b.button.isDefault = true;

    int clicks;
    b.button.onClick ~= (Element sender, RoutedEventArgs args) { ++clicks; };

    auto input = b.window.platform.host;

    b.button.enabled = false;
    input.onMouseMove(50, 20);
    input.onMouseDown(MouseButton.left, 50, 20);
    input.onMouseUp(MouseButton.left, 50, 20);
    input.onKeyDown(Key.enter, ModifierKeys.none, false);
    assert(clicks == 0 && !b.button.isPressed);

    b.button.enabled = true;
    input.onMouseDown(MouseButton.left, 50, 20);
    assert(b.button.isPressed);

    b.button.enabled = false;
    assert(!b.button.isPressed);
    input.onMouseUp(MouseButton.left, 50, 20);
    assert(clicks == 0);

    // The same for one held by the keyboard.
    b.button.enabled = true;
    b.button.focus();
    input.onKeyDown(Key.space, ModifierKeys.none, false);
    assert(b.button.isPressed);

    b.button.enabled = false;
    assert(!b.button.isPressed);
    input.onKeyUp(Key.space, ModifierKeys.none);
    assert(clicks == 0);
}

unittest
{
    // A button that disables itself when it is clicked, which is what one that
    // starts something long does.
    auto b = bench();

    int clicks;
    b.button.onClick ~= (Element sender, RoutedEventArgs args) {
        ++clicks;
        b.button.enabled = false;
    };

    auto input = b.window.platform.host;

    foreach (press; 0 .. 2)
    {
        input.onMouseMove(50, 20);
        input.onMouseDown(MouseButton.left, 50, 20);
        input.onMouseUp(MouseButton.left, 50, 20);
    }

    assert(clicks == 1);
    assert(!b.button.isPressed && !b.button.isFocused && !b.button.isMouseOver);
}

unittest
{
    // The field that had the keyboard checks itself as it is left, and disables
    // the button that is being pressed.
    auto b = bench();

    auto field = new Button;
    b.host.children.add(field);
    b.window.window.updateLayout();
    field.focus();
    field.onLostFocus ~= (Element sender, RoutedEventArgs args) { b.button.enabled = false; };

    int clicks;
    b.button.onClick ~= (Element sender, RoutedEventArgs args) { ++clicks; };

    b.window.platform.host.onMouseMove(50, 20);
    b.window.platform.host.onMouseDown(MouseButton.left, 50, 20);
    assert(!b.button.isPressed && !b.button.isMouseCaptured && !b.button.isFocused);

    b.window.platform.host.onMouseUp(MouseButton.left, 50, 20);
    assert(clicks == 0);
}

unittest
{
    // isDefaulted says beforehand where Enter goes, and the two agree in every
    // case.  One button of the window at most.
    auto w = makeWindow();
    auto host = new TestContainer;
    auto field = new Element;
    field.focusable = true;
    host.children.add(field);

    Button[] buttons;
    int[] clicks;
    foreach (i; 0 .. 3)
    {
        buttons ~= new Button;
        clicks ~= 0;
        host.children.add(buttons[i]);
        buttons[i].onClick ~= (size_t which) {
            return (Element sender, RoutedEventArgs args) { ++clicks[which]; };
        }(i);
    }

    w.window.content = host;
    auto input = w.platform.host;

    // The button Enter is for by its number, or -1 for none of them.
    void enterGoesTo(int expected, string why)
    {
        foreach (i, button; buttons)
            assert(button.isDefaulted == (cast(int) i == expected), why);

        clicks[] = 0;
        input.onKeyDown(Key.enter, ModifierKeys.none, false);
        foreach (i, count; clicks)
            assert(count == (cast(int) i == expected ? 1 : 0), why);
    }

    enterGoesTo(-1, "nobody has been chosen");

    buttons[1].isDefault = true;
    enterGoesTo(1, "chosen, with the keyboard nowhere");
    field.focus();
    enterGoesTo(1, "and with it on something that leaves Enter alone");

    buttons[0].focus();
    enterGoesTo(0, "a button that has the keyboard takes it");
    buttons[1].focus();
    enterGoesTo(1, "the default one as well");
    buttons[2].focus();
    enterGoesTo(2, "from button to button");
    buttons[2].unfocus();
    enterGoesTo(1, "and back when the keyboard is gone");

    // Whatever takes the default button out of the running passes it on.
    buttons[2].isDefault = true;
    enterGoesTo(1, "the first of two");
    buttons[1].enabled = false;
    enterGoesTo(2, "disabled");
    buttons[1].enabled = true;
    enterGoesTo(1, "enabled again");
    buttons[1].visible = false;
    enterGoesTo(2, "hidden");
    buttons[1].visible = true;
    buttons[1].clickMode = ClickMode.hover;
    enterGoesTo(2, "for the mouse alone");
    buttons[1].clickMode = ClickMode.release;
    enterGoesTo(1, "and for both");
    host.children.remove(buttons[1]);
    assert(!buttons[1].isDefaulted && buttons[2].isDefaulted, "taken out");
    host.children.insert(buttons[1], 0);
    enterGoesTo(1, "put back in front");
    buttons[1].isDefault = false;
    enterGoesTo(2, "no longer chosen");

    // A window that is not being typed into has no Enter to promise.
    input.onFocusChanged(false);
    assert(!buttons[2].isDefaulted);
    input.onFocusChanged(true);
    enterGoesTo(2, "until it is again");

    host.enabled = false;
    enterGoesTo(-1, "a panel at once");
    host.enabled = true;
    enterGoesTo(2, "");

    w.window.close();
    assert(!buttons[2].isDefaulted);
}

unittest
{
    // It comes with a whole form that is put into the window, and goes with it.
    auto w = makeWindow();
    auto form = new TestContainer;
    auto inner = new TestContainer;
    auto ok = new Button;
    ok.isDefault = true;
    form.children.add(inner);
    inner.children.add(ok);
    assert(!ok.isDefaulted, "in no window there is no Enter");

    w.window.content = form;
    assert(ok.isDefaulted);
    w.window.content = null;
    assert(!ok.isDefaulted);
}

unittest
{
    // Buttons that change with what is done to them, from one style in the
    // window and with no class of their own.
    import cherry.platform.render : Color;
    import cherry.ui.media : SolidColorBrush;
    import cherry.ui.style : StyleFor;

    auto plain = new SolidColorBrush(Color.white);
    auto hot = new SolidColorBrush(Color.rgb(0.9, 0.9, 1));
    auto pressed = new SolidColorBrush(Color.rgb(0.8, 0.8, 1));
    auto off = new SolidColorBrush(Color.rgb(0.5, 0.5, 0.5));

    auto style = new StyleFor!Button;
    style.background = plain;
    style.padding = Thickness(20);
    style.when(b => b.isMouseOver).background = hot;
    style.when(b => b.isPressed).background = pressed;
    style.when(b => !b.isEnabled).foreground = off;

    auto w = makeWindow();
    auto host = new TestContainer;
    auto button = new Button;
    host.children.add(button);
    w.window.styles.add(style);
    w.window.content = host;
    w.window.updateLayout();
    auto input = w.platform.host;

    assert(button.background is plain && button.padding == Thickness(20));

    input.onMouseMove(50, 20);
    assert(button.background is hot);
    input.onMouseDown(MouseButton.left, 50, 20);
    assert(button.background is pressed && !button.isVisualValid);
    input.onMouseUp(MouseButton.left, 50, 20);
    assert(button.background is hot);
    input.onMouseLeave();
    assert(button.background is plain);

    // The text in it follows, by inheritance.
    auto label = cast(TextBlock) button.content;
    auto usual = label.foreground;
    host.enabled = false;
    assert(label.foreground is off);
    host.enabled = true;
    assert(label.foreground is usual);

    // Taken out of the window it is an ordinary button again.
    host.children.remove(button);
    assert(button.background is null && button.padding != Thickness(20));
}
