module cherry.ui.controls.content_test;

/**
 * The tests of ContentControl that need other controls, a window, or markup.
 *
 * They live outside content.d because window.d imports it: a test importing the
 * window back would put two module constructors into one cycle and abort the
 * binary before main().  Nothing imports this module, so it may import whatever
 * it likes.
 */

version (unittest):

import cherry.core.juice.compiler : JuiceCompiler;
import cherry.platform.window : PlatformWindow, PlatformWindowHost;
import cherry.platform.render : Rect;
import cherry.ui.controls.button;
import cherry.ui.controls.content;
import cherry.ui.controls.control;
import cherry.ui.controls.stackpanel;
import cherry.ui.element;
import cherry.ui.testing : TestPlatformWindow;
import cherry.ui.window;

/*
 * A window written the way an application writes one, on a platform that is not
 * there.
 */
private class Dialog : Window
{
    TestPlatformWindow platform;
    StackPanel buttons;

    this()
    {
        super((PlatformWindowHost host) {
            platform = new TestPlatformWindow(host);
            return cast(PlatformWindow) platform;
        });

        mixin(JuiceCompiler.loadFromText(
            `Dialog {
                 title: "Sure?",
                 padding: 10,
                 content: StackPanel => buttons {
                     spacing: 5,
                     children: [
                         Button { height: 30, text: "Yes" },
                         Button { height: 30, content: Control { cornerRadius: 3 } }
                     ]
                 }
             }`,
            "t.juice", __LINE__));
    }
}

unittest
{
    // Content written in markup, from the window down to what is inside a
    // button.
    auto dialog = new Dialog;

    assert(dialog.title == "Sure?" && dialog.platform.title == "Sure?");
    assert(dialog.content is dialog.buttons);
    assert(dialog.buttons.parent is dialog);
    assert(dialog.buttons.children.length == 2);

    auto yes = cast(Button) dialog.buttons.children[0];
    auto no = cast(Button) dialog.buttons.children[1];

    assert(yes.text == "Yes");
    assert(typeid(no.content) is typeid(Control));
    assert((cast(Control) no.content).cornerRadius == 3);
    assert(no.content.root is dialog);

    dialog.updateLayout();
    assert(dialog.buttons.arrangedRect == Rect(10, 10, 580, 380));
    assert(yes.arrangedRect == Rect(0, 0, 580, 30));
    assert(no.arrangedRect == Rect(0, 35, 580, 30));
}

/*
 * The same window with every element written right into the one it is in.
 */
private class ShortDialog : Window
{
    TestPlatformWindow platform;
    StackPanel buttons;

    this()
    {
        super((PlatformWindowHost host) {
            platform = new TestPlatformWindow(host);
            return cast(PlatformWindow) platform;
        });

        mixin(JuiceCompiler.loadFromText(
            `ShortDialog {
                 title: "Sure?",
                 padding: 10,
                 StackPanel => buttons {
                     spacing: 5,
                     Button { height: 30, text: "Yes" }
                     Button { height: 30, Control { cornerRadius: 3 } }
                 }
             }`,
            "t.juice", __LINE__));
    }
}

unittest
{
    // Without `content` and `children` it is the same window.
    auto dialog = new ShortDialog;

    assert(dialog.title == "Sure?");
    assert(dialog.content is dialog.buttons && dialog.buttons.parent is dialog);
    assert(dialog.buttons.children.length == 2);

    auto yes = cast(Button) dialog.buttons.children[0];
    auto no = cast(Button) dialog.buttons.children[1];

    assert(yes.text == "Yes");
    assert((cast(Control) no.content).cornerRadius == 3);
    assert(no.content.root is dialog);

    dialog.updateLayout();
    assert(dialog.buttons.arrangedRect == Rect(10, 10, 580, 380));
    assert(yes.arrangedRect == Rect(0, 0, 580, 30));
    assert(no.arrangedRect == Rect(0, 35, 580, 30));
}

unittest
{
    // What does not fit is refused while the markup is being compiled: several
    // elements where there is room for one, words where an element goes.
    static class Frame : ContentControl
    {
        void one()()
        {
            mixin(JuiceCompiler.loadFromText(
                `Frame { content: Button {} }`, "t.juice", __LINE__));
        }

        void several()()
        {
            mixin(JuiceCompiler.loadFromText(
                `Frame { content: [ Button {}, Button {} ] }`, "t.juice", __LINE__));
        }

        void severalInside()()
        {
            mixin(JuiceCompiler.loadFromText(
                `Frame { Button {} Button {} }`, "t.juice", __LINE__));
        }

        void words()()
        {
            mixin(JuiceCompiler.loadFromText(
                `Frame { content: "Yes" }`, "t.juice", __LINE__));
        }
    }

    auto frame = new Frame;
    static assert(!__traits(compiles, frame.several()));
    static assert(!__traits(compiles, frame.severalInside()));
    static assert(!__traits(compiles, frame.words()));
    static assert(__traits(compiles, frame.one()));

    // Loading it again puts the new content in place of the old one.
    frame.one();
    auto first = frame.content;
    frame.one();
    assert(first.parent is null);
    assert(frame.content !is first && frame.content.parent is frame);
}
