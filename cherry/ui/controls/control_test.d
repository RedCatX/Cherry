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

import cherry.platform.render : Color, DashStyle, LineCap, RecordingContext, Rect, Thickness;
import cherry.ui.controls.content;
import cherry.ui.controls.control;
import cherry.ui.element;
import cherry.ui.event : RoutedEventArgs;
import cherry.ui.input : MouseButton, onMouseDown;
import cherry.ui.media.brush : SolidColorBrush;
import cherry.ui.media.pen : Pen;
import cherry.ui.testing : makeWindow;

unittest
{
    // The ring is drawn only while the keyboard is here, inside the border,
    // and with the pen the control was given.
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

    control.focus();
    assert(control.isFocused);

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
    control.focus();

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
