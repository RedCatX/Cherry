module cherry.ui.controls.track_test;

/*
 * The parts of a scroll bar put together in a template, as a theme does it, and
 * worked with the mouse in a window.  What each of them does by itself is tested
 * where it is.
 */

version (unittest):

import cherry.core.juice.compiler : JuiceCompiler;
import cherry.platform.render : Rect, Thickness;
import cherry.platform.window : MouseButton;
import cherry.ui.controls;
import cherry.ui.element;
import cherry.ui.event : RoutedEventArgs;
import cherry.ui.templates : Template;
import cherry.ui.testing : makeWindow;

/// The least there is to a control one drags the value of.
private class Dial : RangeBase
{
    this()
    {
        addEventHandler(Thumb.dragStartedEvent, (Element sender, RoutedEventArgs args) {
            _startedAt = part!Track("track").thumbStart;
        });
        addEventHandler(Thumb.dragEvent, (Element sender, RoutedEventArgs args) {
            auto drag = cast(ThumbDragEventArgs) args;
            value = part!Track("track").valueAt(_startedAt + drag.distanceY);
        });
    }

protected:
    override void onTemplateApplied()
    {
        super.onTemplateApplied();

        if (auto less = part!ButtonBase("less"))
            less.onClick ~= (Element sender, RoutedEventArgs args) { value = value - 10; };
        if (auto more = part!ButtonBase("more"))
            more.onClick ~= (Element sender, RoutedEventArgs args) { value = value + 10; };
    }

private:
    float _startedAt;
}

private class Look
{
    Template look;

    this()
    {
        enum line = __LINE__ + 1;
        mixin(JuiceCompiler.loadFromText(q{Look {
            look: Template {
                target: Dial,

                Track => track {
                    minimum: @minimum,
                    maximum: @maximum,
                    value: @value,

                    before: RepeatButton => less { },
                    thumb: Thumb => thumb { minHeight: 20 },
                    after: RepeatButton => more { }
                }
            }
        }}, "look.juice", line));
    }
}

unittest
{
    auto w = makeWindow();
    auto host = new TestContainer;
    auto dial = new Dial;

    dial.template_ = (new Look).look;
    dial.margin = Thickness(50, 100, 0, 0);
    dial.width = 20;
    dial.height = 120;
    dial.horizontalAlignment = HorizontalAlignment.left;
    dial.verticalAlignment = VerticalAlignment.top;
    host.children.add(dial);
    w.window.content = host;
    w.window.updateLayout();

    auto thumb = dial.part!Thumb("thumb");
    auto input = w.platform.host;

    Rect place()
    {
        w.window.updateLayout();
        return thumb.arrangedRect;
    }

    // Each of the three was given to a property of the track, and has a name as well.
    assert(dial.part!Track("track").before is dial.part!RepeatButton("less"));
    assert(place() == Rect(0, 0, 20, 20));

    dial.value = 50;
    assert(place() == Rect(0, 50, 20, 20));

    // Taken near its lower edge, and that is where it stays under the pointer: also
    // when no layout has been done in between.
    input.onMouseMove(60, 168);
    input.onMouseDown(MouseButton.left, 60, 168);
    assert(thumb.isDragging && dial.value == 50);
    input.onMouseMove(60, 170);
    input.onMouseMove(60, 175);
    input.onMouseMove(60, 178);
    assert(dial.value == 60);
    assert(place() == Rect(0, 60, 20, 20));

    // Past the end and back.
    input.onMouseMove(60, 900);
    assert(dial.value == 100 && place() == Rect(0, 100, 20, 20));
    input.onMouseMove(60, 208);
    assert(dial.value == 90);

    // The range grows while the thumb is held, and with the next move it is under the
    // pointer again.
    dial.maximum = 1000;
    assert(place() == Rect(0, 9, 20, 20));
    input.onMouseMove(60, 209);
    assert(dial.value == 910 && place() == Rect(0, 91, 20, 20));

    input.onMouseUp(MouseButton.left, 60, 209);
    assert(!thumb.isDragging);
    input.onMouseMove(60, 150);
    assert(dial.value == 910);

    // Beside the thumb there are the buttons, and the press goes to them.
    input.onMouseDown(MouseButton.left, 60, 150);
    input.onMouseUp(MouseButton.left, 60, 150);
    assert(dial.value == 900);
    dial.value = 0;
    w.window.updateLayout();
    input.onMouseMove(60, 215);
    input.onMouseDown(MouseButton.left, 60, 215);
    input.onMouseUp(MouseButton.left, 60, 215);
    assert(dial.value == 10);
}
