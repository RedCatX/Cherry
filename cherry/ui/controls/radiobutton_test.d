module cherry.ui.controls.radiobutton_test;

/*
 * Radio buttons in a window: who belongs together, and what turns whom off.
 */

version (unittest):

import cherry.core.binding : Bindable;
import cherry.core.juice.compiler : JuiceCompiler;
import cherry.ui.controls;
import cherry.ui.controls.togglebutton_test : Bench;
import cherry.ui.element;
import cherry.ui.event : routedAccessor, RoutedEventArgs;
import cherry.ui.templates : Template;

private:

RadioButton choice(string text, string group = null, bool checked = false)
{
    auto button = new RadioButton;
    button.content = text;
    if (group.length)
        button.group = group;
    button.checked = checked;
    return button;
}

StackPanel panelOf(Element[] children...)
{
    auto panel = new StackPanel;
    foreach (child; children)
        panel.children.add(child);
    return panel;
}

/// Which of them are on.
string on(RadioButton[] buttons...)
{
    string result;
    foreach (button; buttons)
        result ~= button.checked ? 'x' : '-';
    return result;
}

unittest
{
    // One at a time of those side by side, turned on and never off by a click.
    auto a = choice("a"), b = choice("b"), c = choice("c"), other = choice("other", null, true);
    auto box = new CheckBox;
    box.content = "Files";
    box.checked = true;

    auto panel = panelOf(a, b, box, c);
    auto bench = Bench(panelOf(panel, panelOf(other)));
    assert(on(a, b, c) == "---");

    bench.click(b);
    assert(on(a, b, c) == "-x-");
    bench.click(b);
    assert(on(a, b, c) == "-x-");
    bench.click(c);
    assert(on(a, b, c) == "--x" && other.checked && box.checked, "nobody else has a part in it");

    a.checked = true;
    assert(on(a, b, c) == "x--", "the same when the program does it");
    a.checked = false;
    assert(on(a, b, c) == "---", "which may choose none as well");

    // Enter is for others, as with a check box.
    b.focus();
    assert(!bench.enter && !b.checked);
    bench.space();
    assert(b.checked);

    // One that has nothing beside it.
    auto lone = choice("lone");
    lone.checked = true;
    assert(lone.checked);
}

unittest
{
    // The one that is turned off is heard of first, so whoever hears of the other finds it
    // all done.  One change is one piece of news from each.
    auto a = choice("a", null, true), b = choice("b");
    auto panel = panelOf(a, b);
    auto bench = Bench(panel);

    string[] heard;
    routedAccessor(panel, ToggleButton.toggleEvent) ~= (Element, RoutedEventArgs args) {
        heard ~= (args.source is a ? "a " : "b ") ~ on(a, b);
    };
    b.onClick ~= (Element, RoutedEventArgs) { heard ~= "click " ~ on(a, b); };

    bench.click(b);
    assert(heard == ["a -x", "b -x", "click -x"]);

    heard = null;
    bench.click(b);
    assert(heard == ["click -x"]);
}

unittest
{
    // Somebody who chooses again on the way has the last word.
    auto a = choice("a", null, true), b = choice("b"), c = choice("c");
    auto bench = Bench(panelOf(a, b, c));

    a.onToggle ~= (Element, RoutedEventArgs) { if (!a.checked) c.checked = true; };
    b.checked = true;
    assert(on(a, b, c) == "--x");
}

unittest
{
    // A name brings those together that are in different places, and keeps those apart that
    // are in one.
    auto a = choice("a", "size"), b = choice("b", "size"), x = choice("x", "color"),
         y = choice("y", "color"), plain = choice("plain");
    auto bench = Bench(panelOf(panelOf(a, x, plain), panelOf(b, y)));

    bench.click(a);
    bench.click(x);
    bench.click(plain);
    assert(on(a, b, x, y, plain) == "x-x-x");
    bench.click(b);
    assert(on(a, b, x, y, plain) == "-xx-x");
    bench.click(y);
    assert(on(a, b, x, y, plain) == "-x-xx");

    // Another window is another matter.
    auto elsewhere = choice("elsewhere", "size");
    auto second = Bench(panelOf(elsewhere));
    second.click(elsewhere);
    assert(elsewhere.checked && b.checked);

    // With another name it belongs to others, and being the later one it stays.
    y.group = "size";
    assert(on(a, b, x, y, plain) == "---xx");
    y.group = "";
    assert(y.checked);
}

unittest
{
    // Of two that are on the later one stays, and so does one that is put beside others.
    auto a = choice("a", null, true), b = choice("b", null, true);
    auto panel = panelOf(a, b);
    assert(on(a, b) == "-x");

    auto c = choice("c", null, true);
    panel.children.insert(c, 0);
    assert(on(a, b, c) == "--x");

    // One that has left takes no part any more.
    c.detach();
    a.checked = true;
    assert(on(a, b, c) == "x-x");

    // By name wherever it is put, as long as it is put there itself.
    auto one = choice("one", "n", true), two = choice("two", "n", true);
    auto inner = panelOf(two);
    auto all = panelOf(inner, one);
    assert(on(one, two) == "x-");
}

enum Pace { slow, normal, quick }

class Settings
{
    mixin Bindable!(Pace, "pace",
                    bool, "isLeft",
                    bool, "isRight");
}

class Form : StackPanel
{
    this(Settings settings)
    {
        this.settings = settings;

        enum line = __LINE__ + 1;
        mixin(JuiceCompiler.loadFromText(q{Form {
            StackPanel {
                RadioButton => slow { content: "Slow", checked: @{ settings.pace == Pace.slow } }
                RadioButton => normal { content: "Normal", checked: @{ settings.pace == Pace.normal } }
                RadioButton => quick { content: "Quick", checked: @{ settings.pace == Pace.quick } }
            }
            RadioButton => left { group: "side", content: "Left", checked: @@settings.isLeft }
            RadioButton => right { group: "side", content: "Right", checked: @@settings.isRight }
            RadioButton => first { content: "First", checked: true }
            RadioButton => last { content: "Last", checked: true }
        }}, "form.juice", line));

        slow.onClick ~= (Element, RoutedEventArgs) { settings.pace = Pace.slow; };
        normal.onClick ~= (Element, RoutedEventArgs) { settings.pace = Pace.normal; };
        quick.onClick ~= (Element, RoutedEventArgs) { settings.pace = Pace.quick; };
    }

    Settings settings;
    RadioButton slow, normal, quick, left, right, first, last;
}

unittest
{
    // Behind them may be one value for all or one for each, and neither loses its hold.
    auto settings = new Settings;
    settings.isLeft = true;
    auto form = new Form(settings);
    auto bench = Bench(form);
    assert(on(form.slow, form.normal, form.quick) == "x--");
    assert(on(form.first, form.last) == "-x", "both were on in the markup");

    bench.click(form.quick);
    assert(settings.pace == Pace.quick && on(form.slow, form.normal, form.quick) == "--x");
    settings.pace = Pace.normal;
    assert(on(form.slow, form.normal, form.quick) == "-x-");
    bench.click(form.slow);
    assert(settings.pace == Pace.slow && on(form.slow, form.normal, form.quick) == "x--");
    settings.pace = Pace.normal;
    assert(on(form.slow, form.normal, form.quick) == "-x-", "nor has the one that was turned off");

    bench.click(form.right);
    assert(settings.isRight && !settings.isLeft && on(form.left, form.right) == "-x");
    settings.isLeft = true;
    assert(!settings.isRight && on(form.left, form.right) == "x-");
}

/// Something with a choice in its template.
class Chooser : Control
{
}

class Looks
{
    Template chooser;

    this()
    {
        enum line = __LINE__ + 1;
        mixin(JuiceCompiler.loadFromText(q{Looks {
            chooser: Template {
                target: Chooser,

                StackPanel {
                    RadioButton => yes { content: "Yes", checked: true }
                    RadioButton => no { content: "No" }
                }
            }
        }}, "looks.juice", line));
    }
}

unittest
{
    // In a template each control has a set of its own.
    auto looks = new Looks;
    auto first = new Chooser, second = new Chooser;
    first.template_ = looks.chooser;
    second.template_ = looks.chooser;
    auto bench = Bench(panelOf(first, second));

    string state(Chooser c) { return on(c.part!RadioButton("yes"), c.part!RadioButton("no")); }

    assert(state(first) == "x-" && state(second) == "x-");
    bench.click(first.part("no"));
    assert(state(first) == "-x" && state(second) == "x-");
    bench.click(first.part("yes"));
    assert(state(first) == "x-");
}
