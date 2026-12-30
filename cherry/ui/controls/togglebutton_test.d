module cherry.ui.controls.togglebutton_test;

/*
 * A toggle button in a window, clicked, bound to things and as a part of a template.
 */

version (unittest):

import cherry.core.binding : Bindable;
import cherry.core.juice.compiler : JuiceCompiler;
import cherry.core.obj : ValueOrigin;
import cherry.core.property;
import cherry.core.rtti;
import cherry.core.value : Value;
import cherry.platform.window : PlatformWindowHost;
import cherry.ui.controls;
import cherry.ui.element;
import cherry.ui.event : routedAccessor, RoutedEventArgs;
import cherry.ui.input;
import cherry.ui.style : StyleFor;
import cherry.ui.templates : Template;
import cherry.ui.testing : makeWindow, TestWindow;

private:

/// A window that is all one element, with something to click on in it.
package struct Bench
{
    TestWindow window;

    this(Element content)
    {
        window = makeWindow();
        window.window.content = content;
        window.window.updateLayout();
    }

    @property PlatformWindowHost input() { return window.platform.host; }

    /// A click with the mouse, in the middle of it.
    void click(Element target)
    {
        press(target);
        input.onMouseUp(MouseButton.left, _x, _y);
    }

    void press(Element target)
    {
        import cherry.platform.render : Point;

        window.window.updateLayout();
        immutable at = target.toRootSpace(Point(target.actualWidth / 2, target.actualHeight / 2));
        _x = cast(int) at.x;
        _y = cast(int) at.y;
        input.onMouseMove(_x, _y);
        input.onMouseDown(MouseButton.left, _x, _y);
    }

    bool enter(bool isRepeat = false)
    {
        return input.onKeyDown(Key.enter, ModifierKeys.none, isRepeat);
    }

    /// Space, from the press to the release.
    void space()
    {
        input.onKeyDown(Key.space, ModifierKeys.none, false);
        input.onKeyUp(Key.space, ModifierKeys.none);
    }

    int _x, _y;
}

unittest
{
    // On and off by turns, with the mouse and with the keyboard.
    auto button = new ToggleButton;
    auto b = Bench(button);
    assert(!button.checked);

    b.click(button);
    assert(button.checked);
    b.click(button);
    assert(!button.checked);

    // Nothing has happened before it is let go, and nothing does if that is elsewhere.
    b.press(button);
    assert(!button.checked && button.isPressed);
    b.input.onMouseMove(-10, -10);
    b.input.onMouseUp(MouseButton.left, -10, -10);
    assert(!button.checked);

    button.focus();
    b.input.onKeyDown(Key.space, ModifierKeys.none, false);
    assert(!button.checked);
    b.input.onKeyUp(Key.space, ModifierKeys.none);
    assert(button.checked);

    // Enter once for each time it is pressed, however long it is held.
    assert(b.enter && !button.checked);
    assert(b.enter(true) && !button.checked);
    assert(b.enter(true) && !button.checked);
    assert(b.enter && button.checked);

    button.clickMode = ClickMode.press;
    b.press(button);
    assert(!button.checked);
    b.input.onMouseUp(MouseButton.left, 50, 20);
    assert(!button.checked);

    button.enabled = false;
    b.click(button);
    assert(!button.checked);
}

unittest
{
    // onToggle tells of every change and comes first, onClick of every click.
    auto button = new ToggleButton;
    button.content = "Bold";
    auto panel = new StackPanel;
    panel.children.add(button);
    auto b = Bench(panel);

    string[] heard;
    void note(string what) { heard ~= what ~ (button.checked ? " on" : " off"); }

    button.onToggle ~= (Element, RoutedEventArgs) { note("toggle"); };
    button.onClick ~= (Element, RoutedEventArgs) { note("click"); };
    routedAccessor(panel, ToggleButton.toggleEvent) ~= (Element sender, RoutedEventArgs args) {
        assert(sender is panel && args.source is button);
        note("panel");
    };

    b.click(button);
    assert(heard == ["toggle on", "panel on", "click on"]);

    heard = null;
    button.checked = false;
    button.checked = false;
    assert(heard == ["toggle off", "panel off"], "the program is heard of too, but only once");
}

/// What the buttons below show.
class Player
{
    mixin Bindable!(bool, "isPlaying",
                    bool, "isMuted",
                    int,  "speed");
}

class Controls : StackPanel
{
    this(Player player)
    {
        this.player = player;

        enum line = __LINE__ + 1;
        mixin(JuiceCompiler.loadFromText(q{Controls {
            ToggleButton => plain { checked: true, content: "Plain" }
            ToggleButton => play { checked: @player.isPlaying, content: "Play" }
            ToggleButton => mute { checked: @@player.isMuted, content: "Mute" }
            ToggleButton => fast { checked: @{ player.speed > 1 }, content: "Fast" }
        }}, "controls.juice", line));
    }

    Player player;
    ToggleButton plain, play, mute, fast;
}

unittest
{
    // A click goes to where the value comes from, or leaves it to the program.
    auto player = new Player;
    auto all = new Controls(player);
    auto b = Bench(all);

    assert(all.plain.checked);
    b.click(all.plain);
    assert(!all.plain.checked);

    b.click(all.mute);
    assert(player.isMuted && all.mute.checked);
    player.isMuted = false;
    assert(!all.mute.checked);

    int clicks;
    all.play.onClick ~= (Element, RoutedEventArgs) { ++clicks; };
    b.click(all.play);
    assert(clicks == 1 && !all.play.checked && !player.isPlaying, "nobody has done anything about it");
    player.isPlaying = true;
    assert(all.play.checked, "and it is still listening");

    all.fast.onClick ~= (Element, RoutedEventArgs) { player.speed = player.speed > 1 ? 1 : 2; };
    b.click(all.fast);
    assert(player.speed == 2 && all.fast.checked);
    b.click(all.fast);
    assert(player.speed == 1 && !all.fast.checked);
}

/// Something that opens and closes, with a button for that in its template.
class Drawer : Control
{
    shared static this()
    {
        PropertyMetadata openMeta;
        openMeta.defaultValue = Value(false);
        openProperty = Property.register("open", getRtti!bool(), getRtti!Drawer(), openMeta);
    }

    static immutable(Property) openProperty;

    @property bool open() const { return getValue(openProperty).get!bool; }
    @property void open(bool value) { setValue(openProperty, Value(value)); }
}

class Looks
{
    Template drawer;

    this()
    {
        enum line = __LINE__ + 1;
        mixin(JuiceCompiler.loadFromText(q{Looks {
            drawer: Template {
                target: Drawer,

                StackPanel {
                    ToggleButton => handle { checked: @open, content: "Open" }
                    ToggleButton => pin { checked: true, content: "Pin" }
                }
            }
        }}, "looks.juice", line));
    }
}

unittest
{
    // A part of a template shows what the control is, before and after it is clicked.
    auto drawer = new Drawer;
    drawer.template_ = (new Looks).drawer;
    auto b = Bench(drawer);

    auto handle = drawer.part!ToggleButton("handle");
    auto pin = drawer.part!ToggleButton("pin");

    b.click(handle);
    assert(!handle.checked && !drawer.open);

    routedAccessor(drawer, ButtonBase.clickEvent) ~= (Element, RoutedEventArgs args) {
        if (args.originalSource is handle)
            drawer.offerValue(Drawer.openProperty, Value(!drawer.open));
    };
    b.click(handle);
    assert(handle.checked && drawer.open);
    drawer.open = false;
    assert(!handle.checked);
    assert(handle.valueOrigin(ToggleButton.checkedProperty) == ValueOrigin.template_);

    // What the template only starts out with is the user's to change.
    b.click(pin);
    assert(!pin.checked);
}

unittest
{
    // A style can look different for one that is on.
    auto style = new StyleFor!ToggleButton;
    style.opacity = 0.5f;
    style.when(t => t.checked).opacity = 1;

    auto button = new ToggleButton;
    button.style = style;
    auto b = Bench(button);

    assert(button.opacity == 0.5f);
    b.click(button);
    assert(button.opacity == 1);
}
