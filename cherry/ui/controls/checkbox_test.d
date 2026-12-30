module cherry.ui.controls.checkbox_test;

/*
 * A check box in a window: alone, for many others, and beside a default button.
 */

version (unittest):

import cherry.core.binding : Bindable;
import cherry.core.juice.compiler : JuiceCompiler;
import cherry.platform.window : Key, ModifierKeys, MouseButton;
import cherry.ui.controls;
import cherry.ui.controls.togglebutton_test : Bench;
import cherry.ui.element;
import cherry.ui.event : RoutedEventArgs;
import cherry.ui.templates : Template;

private:

/// The least there is to look at, which is the words, with some room around them.
class Looks
{
    Template box;

    this()
    {
        enum line = __LINE__ + 1;
        mixin(JuiceCompiler.loadFromText(q{Looks {
            box: Template {
                target: CheckBox,

                ContentPresenter {
                    margin: @padding,
                    horizontalAlignment: @horizontalContentAlignment,
                    verticalAlignment: @verticalContentAlignment
                }
            }
        }}, "looks.juice", line));
    }
}

unittest
{
    // The third state is taken away by a click, which turns the box on, and never comes
    // back by another one.
    auto box = new CheckBox;
    box.content = "Files";
    auto b = Bench(box);

    string[] heard;
    void note(string what)
    {
        heard ~= what ~ (box.mixed ? " mixed" : "") ~ (box.checked ? " on" : " off");
    }
    box.onToggle ~= (Element, RoutedEventArgs) { note("toggle"); };
    box.onClick ~= (Element, RoutedEventArgs) { note("click"); };

    box.mixed = true;
    assert(heard == ["toggle mixed off"]);

    heard = null;
    b.click(box);
    assert(box.checked && !box.mixed);
    assert(heard == ["toggle on", "click on"], "one click, one change");

    heard = null;
    b.click(box);
    b.click(box);
    assert(heard == ["toggle off", "click off", "toggle on", "click on"]);

    // One that is on underneath stays on.
    box.mixed = true;
    assert(box.checked);
    heard = null;
    b.click(box);
    assert(box.checked && !box.mixed && heard == ["toggle on", "click on"]);

    // The program may change one without the other.
    box.mixed = true;
    box.checked = false;
    assert(box.mixed);
    box.mixed = false;
    assert(!box.checked);
}

/// Several things of which each can be chosen.
class List
{
    mixin Bindable!(int, "chosen",
                    int, "count",
                    bool, "isAll");
}

class Form : StackPanel
{
    this(List list)
    {
        this.list = list;

        enum line = __LINE__ + 1;
        mixin(JuiceCompiler.loadFromText(q{Form {
            CheckBox => all {
                content: "All of them",
                checked: @{ list.chosen == list.count },
                mixed: @{ list.chosen > 0 && list.chosen < list.count }
            }
            CheckBox => half { content: "By itself", checked: @@list.isAll, mixed: true }
        }}, "form.juice", line));
    }

    List list;
    CheckBox all, half;
}

unittest
{
    // One for many: it shows how things are, and a click is a wish.
    auto list = new List;
    list.count = 3;
    list.chosen = 1;

    auto form = new Form(list);
    auto b = Bench(form);
    assert(form.all.mixed && !form.all.checked);

    int told;
    form.all.onToggle ~= (Element, RoutedEventArgs) { ++told; };
    b.click(form.all);
    assert(form.all.mixed && told == 0, "nobody has granted it");

    form.all.onClick ~= (Element, RoutedEventArgs) { list.chosen = form.all.checked ? 0 : list.count; };
    b.click(form.all);
    assert(list.chosen == 3 && form.all.checked && !form.all.mixed);
    b.click(form.all);
    assert(list.chosen == 0 && !form.all.checked && !form.all.mixed);
    list.chosen = 2;
    assert(form.all.mixed);

    // Both ways, out of the third state as well.
    b.click(form.half);
    assert(list.isAll && form.half.checked && !form.half.mixed);
    list.isAll = false;
    assert(!form.half.checked);
}

unittest
{
    // Space is for the box and Enter for the default button, which says so all the while.
    auto box = new CheckBox;
    box.content = "Files";
    auto button = new Button;
    button.content = "Copy";
    button.isDefault = true;

    auto panel = new StackPanel;
    panel.children.add(box);
    panel.children.add(button);
    auto b = Bench(panel);

    int pressed;
    button.onClick ~= (Element, RoutedEventArgs) { ++pressed; };

    box.focus();
    assert(button.isDefaulted);
    b.space();
    assert(box.checked && pressed == 0);

    assert(b.enter);
    assert(box.checked && pressed == 1);

    // It takes back a press with Space, like any other key.
    b.input.onKeyDown(Key.space, ModifierKeys.none, false);
    assert(box.isPressed);
    b.enter();
    assert(!box.isPressed && pressed == 2);
    b.input.onKeyUp(Key.space, ModifierKeys.none);
    assert(box.checked);

    // With no such button it goes on to whoever wants it.
    button.isDefault = false;
    assert(!b.enter && box.checked);
}

unittest
{
    // The words are a part of it, and the room beside them is not.
    auto box = new CheckBox;
    box.template_ = (new Looks).box;
    box.content = "Files";

    auto panel = new StackPanel;
    panel.children.add(box);
    auto b = Bench(panel);

    assert(box.actualWidth > 0 && box.actualWidth < panel.actualWidth / 2);
    immutable width = cast(int) box.actualWidth;

    void click(int x)
    {
        b.input.onMouseMove(x, 5);
        b.input.onMouseDown(MouseButton.left, x, 5);
        b.input.onMouseUp(MouseButton.left, x, 5);
    }

    click(width + 20);
    assert(!box.checked);
    click(width - 2);
    assert(box.checked);

    // Where the program wants it otherwise it has only to say so.
    box.horizontalAlignment = HorizontalAlignment.stretch;
    b.window.window.updateLayout();
    assert(box.actualWidth == panel.actualWidth);
}
