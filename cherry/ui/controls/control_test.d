module cherry.ui.controls.control_test;

/**
 * The tests of Control that need a window.
 *
 * They live outside control.d because a Window is a Control: window.d imports
 * control.d, both have a module constructor, and a test importing the window
 * back would abort the binary before main().  Nothing imports this module, so
 * it may import whatever it likes.
 */

version (unittest):

import cherry.core.juice.compiler : JuiceCompiler;
import cherry.core.value : Value;
import cherry.platform.render : Color, DashStyle, FontWeight, LineCap, RecordingContext, Rect,
                                Thickness;
import cherry.ui.controls.button;
import cherry.ui.controls.content;
import cherry.ui.controls.control;
import cherry.ui.controls.stackpanel;
import cherry.ui.controls.textblock;
import cherry.ui.element;
import cherry.ui.event : RoutedEventArgs;
import cherry.ui.input : Key, ModifierKeys, MouseButton, onMouseDown;
import cherry.ui.media.brush : SolidColorBrush;
import cherry.ui.media.pen : Pen;
import cherry.ui.testing : makeWindow;

unittest
{
    // The ring is drawn only while the keyboard is here and came by itself,
    // inside the border, and with the pen the control was given.
    auto w = makeWindow();

    auto control = new Control;
    control.width = 100;
    control.height = 40;
    control.horizontalAlignment = HorizontalAlignment.left;
    control.verticalAlignment = VerticalAlignment.top;
    control.borderThickness = Thickness(2);
    control.borderBrush = new SolidColorBrush(Color.black);

    w.window.content = control;
    w.window.updateLayout();

    auto before = new RecordingContext;
    control.renderSubtree(before);
    immutable unfocused = before.entries.length;

    w.platform.host.onMouseDown(MouseButton.left, 50, 20);
    assert(control.isFocused);

    auto clicked = new RecordingContext;
    control.renderSubtree(clicked);
    assert(clicked.entries.length == unfocused, "somebody who clicked knows where");

    control.unfocus();
    w.platform.host.onKeyDown(Key.tab, ModifierKeys.none, false);
    assert(control.isFocused && !control.isVisualValid);

    auto after = new RecordingContext;
    control.renderSubtree(after);

    assert(after.entries.length == unfocused + 1, "one more thing drawn, and only one");

    auto ring = after.entries[$ - 1];
    assert(ring.kind == RecordingContext.Kind.drawRectangle);
    assert(ring.stroke.dashStyle == DashStyle.dot, "dotted, the way a focus ring is");
    assert(ring.stroke.dashCap == LineCap.square,
           "and with a cap, or a dot of zero length would draw nothing");

    // Inside the 2-wide border, inset by one, and pulled in by half the stroke.
    assert(ring.rect == Rect(3.5f, 3.5f, 93, 33));

    control.unfocus();

    auto gone = new RecordingContext;
    control.renderSubtree(gone);
    assert(gone.entries.length == unfocused, "and it goes when the keyboard does");
}

unittest
{
    // The pen is a property, so a theme can replace the ring -- and a pen with
    // no brush is how to ask for no ring at all.
    auto w = makeWindow();

    auto control = new Control;
    control.width = 100;
    control.height = 40;
    control.horizontalAlignment = HorizontalAlignment.left;
    control.verticalAlignment = VerticalAlignment.top;
    w.window.content = control;
    w.window.updateLayout();
    w.platform.host.onKeyDown(Key.tab, ModifierKeys.none, false);

    auto own = new Pen(new SolidColorBrush(Color.white), 3);
    control.focusPen = own;

    auto context = new RecordingContext;
    control.renderSubtree(context);

    assert(context.entries.length == 1);
    assert(context.entries[0].stroke.thickness == 3);
    assert(context.entries[0].stroke.dashStyle == DashStyle.solid, "this one is not dotted");

    control.focusPen = new Pen;   // no brush: nothing to draw with

    auto silent = new RecordingContext;
    control.renderSubtree(silent);
    assert(silent.entries.length == 0);
}

unittest
{
    // Clicking puts the keyboard on the control, and does not claim the press
    // while doing it -- a control that also acts on the click still can.
    auto w = makeWindow();

    auto control = new Control;
    control.width = 100;
    control.height = 40;
    control.horizontalAlignment = HorizontalAlignment.left;
    control.verticalAlignment = VerticalAlignment.top;
    w.window.content = control;
    w.window.updateLayout();

    int windowHeard;
    w.window.onMouseDown ~= (Element sender, RoutedEventArgs args) { ++windowHeard; };

    w.platform.host.onMouseDown(MouseButton.left, 50, 20);

    assert(control.isFocused);
    assert(windowHeard == 1, "taking the focus is not dealing with the press");

    // The right button is not how anything is focused.
    control.unfocus();
    w.platform.host.onMouseDown(MouseButton.right, 50, 20);
    assert(!control.isFocused);
}

unittest
{
    // A click goes to the innermost control that can take the keyboard, and
    // the one it sits in does not take the keyboard away from it again.
    auto w = makeWindow();

    auto outer = new ContentControl;
    auto inner = new Control;
    inner.width = 100;
    inner.height = 40;
    inner.horizontalAlignment = HorizontalAlignment.left;
    inner.verticalAlignment = VerticalAlignment.top;
    outer.content = inner;
    w.window.content = outer;
    w.window.updateLayout();

    w.platform.host.onMouseDown(MouseButton.left, 50, 20);
    assert(inner.isFocused && !outer.isFocused);

    // Beside it there is only the outer one.
    w.platform.host.onMouseDown(MouseButton.left, 300, 200);
    assert(outer.isFocused && !inner.isFocused);

    // And one that takes no keyboard leaves it to the one around it.
    inner.focusable = false;
    outer.unfocus();
    w.platform.host.onMouseDown(MouseButton.left, 50, 20);
    assert(outer.isFocused);
}

unittest
{
    // The font and the colour set on a control are for the text in it, however
    // deep, and there is only one set of them.
    static assert(__traits(isSame, Control.fontSizeProperty, TextBlock.fontSizeProperty));
    assert(Button.foregroundProperty is TextBlock.foregroundProperty);

    auto w = makeWindow();
    auto panel = new StackPanel;
    auto button = new Button;
    auto label = cast(TextBlock) button.content;
    auto caption = new TextBlock;

    panel.children.add(button);
    panel.children.add(caption);
    w.window.content = panel;

    immutable usual = caption.fontSize;
    assert(w.window.fontSize == usual && button.fontSize == usual);

    w.window.fontSize = 20;
    assert(button.fontSize == 20 && label.fontSize == 20 && caption.fontSize == 20);

    // The nearest one is in effect.
    button.fontSize = 30;
    caption.fontWeight = FontWeight.bold;
    w.window.fontWeight = FontWeight.light;
    assert(label.fontSize == 30 && caption.fontSize == 20);
    assert(label.fontWeight == FontWeight.light && caption.fontWeight == FontWeight.bold);

    // And is in effect for what comes in later, for as long as it is there.
    auto other = new TextBlock;
    button.content = other;
    assert(other.fontSize == 30 && label.fontSize == usual);

    button.clearValue(Button.fontSizeProperty);
    assert(other.fontSize == 20);
}

unittest
{
    // The text acts on what it hears: a colour is drawn anew, a font is
    // measured anew, and neither touches text with a value of its own.
    auto w = makeWindow();
    auto panel = new StackPanel;
    auto button = new Button;
    auto label = cast(TextBlock) button.content;
    auto own = new TextBlock;

    button.text = "Yes";
    own.text = "own";
    own.fontSize = 10;
    own.foreground = new SolidColorBrush(Color.black);

    panel.children.add(button);
    panel.children.add(own);
    w.window.content = panel;
    w.window.updateLayout();
    assert(label.isMeasureValid && label.isVisualValid);

    auto red = new SolidColorBrush(Color.rgb(1, 0, 0));
    button.foreground = red;
    assert(label.foreground is red);
    assert(label.isMeasureValid && !label.isVisualValid);

    auto drawn = new RecordingContext;
    label.renderSubtree(drawn);
    assert(drawn.entries[0].color == Color.rgb(1, 0, 0));

    w.window.updateLayout();
    w.window.fontSize = 40;
    assert(!label.isMeasureValid);
    assert(own.isMeasureValid && own.fontSize == 10);
}

version (unittest)
{
   /// Text properties in markup: on a control by name, on a panel as attached.
    private static class Page : ContentControl
    {
        StackPanel panel;
        TextBlock near;
        Button button;

        this()
        {
            mixin(JuiceCompiler.loadFromText(
                `Page {
                     fontSize: 14,
                     StackPanel => panel {
                         TextBlock.fontSize: 18,
                         TextBlock => near { text: "One" }
                         Button => button { fontSize: 22, text: "Two" }
                     }
                 }`,
                "t.juice", __LINE__));
        }
    }
}

unittest
{
    auto page = new Page;

    assert(page.fontSize == 14);
    assert(page.near.fontSize == 18);
    assert((cast(TextBlock) page.button.content).fontSize == 22);

    page.panel.clearValue(TextBlock.fontSizeProperty);
    assert(page.near.fontSize == 14);
}

version (unittest)
{
    /// Switching off in markup: a panel by hand, a button after another one.
    private static class Form : ContentControl
    {
        StackPanel group;
        Button first;
        Button second;

        this()
        {
            mixin(JuiceCompiler.loadFromText(
                `Form {
                     StackPanel => group {
                         enabled: false,
                         Button => first { text: "One" }
                         Button => second { text: "Two", enabled: @first.enabled }
                     }
                 }`,
                "t.juice", __LINE__));
        }
    }
}

unittest
{
    auto form = new Form;

    assert(!form.group.enabled);
    assert(form.first.enabled && !form.first.isEnabled);
    assert(form.second.enabled && !form.second.isEnabled);

    form.group.enabled = true;
    assert(form.first.isEnabled && form.second.isEnabled);

    form.first.enabled = false;
    assert(!form.second.enabled && !form.second.isEnabled);
}
