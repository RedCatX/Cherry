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
import cherry.core.value : Value;
import cherry.platform.render : Rect, Thickness;
import cherry.ui.controls.border;
import cherry.ui.controls.button;
import cherry.ui.controls.content;
import cherry.ui.controls.contentpresenter;
import cherry.ui.controls.control;
import cherry.ui.controls.stackpanel;
import cherry.ui.controls.textblock;
import cherry.ui.element;
import cherry.ui.event : RoutedEventArgs;
import cherry.ui.input : MouseButton, onMouseDown;
import cherry.ui.style : StyleFor;
import cherry.ui.templates : TemplateFor;
import cherry.ui.testing : TestPlatformWindow, makeWindow;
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
                         Button { height: 30, content: "Yes" },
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
    assert(dialog.content == dialog.buttons);
    assert(dialog.buttons.parent is dialog);
    assert(dialog.buttons.children.length == 2);

    auto yes = cast(Button) dialog.buttons.children[0];
    auto no = cast(Button) dialog.buttons.children[1];

    assert(yes.content == "Yes");
    assert(typeid(no.childAt(0)) is typeid(Control));
    assert(no.content.get!Control.cornerRadius == 3);
    assert(no.childAt(0).root is dialog);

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
                     Button { height: 30, content: "Yes" }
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
    assert(dialog.content == dialog.buttons && dialog.buttons.parent is dialog);
    assert(dialog.buttons.children.length == 2);

    auto yes = cast(Button) dialog.buttons.children[0];
    auto no = cast(Button) dialog.buttons.children[1];

    assert(yes.content == "Yes");
    assert(no.content.get!Control.cornerRadius == 3);
    assert(no.childAt(0).root is dialog);

    dialog.updateLayout();
    assert(dialog.buttons.arrangedRect == Rect(10, 10, 580, 380));
    assert(yes.arrangedRect == Rect(0, 0, 580, 30));
    assert(no.arrangedRect == Rect(0, 35, 580, 30));
}

unittest
{
    // Words go where an element does.  Several elements where there is room for
    // one are refused while the markup is being compiled.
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

    frame.words();
    assert(frame.content == "Yes");

    // Loading it again puts the new content in place of the old one.
    frame.one();
    auto first = frame.childAt(0);
    frame.one();
    assert(first.parent is null);
    assert(frame.childAt(0) !is first && frame.childAt(0).parent is frame);
}

version (unittest)
{
    /// Something that says when it leaves.
    private final class Leaver : Button
    {
        void delegate() left;

        protected override void onDetached(Element oldParent)
        {
            super.onDetached(oldParent);

            if (left !is null)
                left();
        }
    }

    /// A border with the content inside of it.
    private TemplateFor!Button framedLook()
    {
        auto look = new TemplateFor!Button;
        auto presenter = look.add!Border("border").add!ContentPresenter("presenter");
        presenter.margin = b => b.padding;
        return look;
    }
}

unittest
{
    // In a template the content is shown by the presenter, and goes on belonging
    // to the control.
    auto w = makeWindow();
    auto button = new Button;
    auto inner = new Button;
    button.horizontalAlignment = HorizontalAlignment.left;
    button.verticalAlignment = VerticalAlignment.top;
    button.padding = Thickness(5);
    button.fontSize = 30;
    button.template_ = framedLook();
    button.content = inner;
    inner.width = 40;
    inner.height = 20;
    w.window.content = button;
    w.window.updateLayout();

    auto presenter = button.part!ContentPresenter("presenter");
    assert(inner.parent is button && inner.visualParent is presenter);
    assert(button.childCount == 1 && button.childAt(0) is inner && presenter.childCount == 0);
    assert(button.content == inner && presenter.content == inner);
    assert(button.actualWidth == 50 && button.actualHeight == 30);
    assert(inner.fontSize == 30 && inner.templateOwner is null);

    // Under the mouse it is the inner one, wherever that is heard, and around it
    // the outer one and not the border.
    Element[] sources;
    w.window.onMouseDown ~= (Element sender, RoutedEventArgs args) { sources ~= args.source; };
    w.platform.host.onMouseDown(MouseButton.right, 10, 10);
    w.platform.host.onMouseDown(MouseButton.right, 2, 2);
    assert(sources == [cast(Element) inner, button]);

    // Words are shown by a text that the presenter has made, in the same place.
    button.content = "Close";
    assert(inner.parent is null && inner.visualParent is null && button.childCount == 0);
    auto label = cast(TextBlock) presenter.visualChild(0);
    assert(label.text == "Close" && label.fontSize == 30);
    button.content = 5;
    assert(label.text == "5" && presenter.visualChild(0) is label);

    button.content = null;
    assert(presenter.visualChildCount == 0);

    // While there is a template to build, no text is made only to be thrown away.
    auto other = new Button;
    other.template_ = framedLook();
    other.content = "Close";
    assert(other.visualChildCount == 0);
    other.applyTemplate();
    assert(other.part("presenter").visualChildCount == 1);
}

unittest
{
    // A text that is not needed any more is not laid out with the rest.
    auto w = makeWindow();
    auto button = new Button;
    button.content = "Close";
    auto label = cast(TextBlock) button.visualChild(0);
    button.template_ = framedLook();
    w.window.content = button;
    w.window.updateLayout();
    assert(label.visualParent is null && !label.isMeasureValid);
    assert((cast(TextBlock) button.part("presenter").visualChild(0)).isMeasureValid);
}

unittest
{
    // The content stays when the template goes, and so does the keyboard on it.
    auto w = makeWindow();
    auto button = new Button;
    auto inner = new Leaver;
    button.content = inner;
    w.window.content = button;
    w.window.updateLayout();
    inner.focus();

    size_t left;
    inner.left = { ++left; };

    foreach (look; [framedLook(), framedLook(), null, framedLook()])
    {
        button.template_ = look;
        w.window.updateLayout();
        assert(inner.isFocused && inner.parent is button);
        assert(inner.visualParent is (look is null ? button : button.part("presenter")));
    }

    assert(left == 0, "it never was out of the window");

    // With no place for it in the template it is in the control and not shown, and
    // the keyboard cannot stay on it.
    auto bare = new TemplateFor!Button;
    bare.add!Border;
    button.template_ = bare;
    w.window.updateLayout();
    assert(inner.parent is button && inner.visualParent is null && inner.root is w.window);
    assert(!inner.isFocused);

    button.template_ = null;
    w.window.updateLayout();
    assert(inner.visualParent is button);
}

unittest
{
    // A presenter that was given something to show is not for the content of the
    // control; the next one is.
    auto w = makeWindow();
    auto look = new TemplateFor!Button;
    auto row = look.add!StackPanel;
    row.add!ContentPresenter("sign").content = "!";
    row.add!ContentPresenter("size").content = b => b.fontSize;
    row.add!ContentPresenter("content");
    row.add!ContentPresenter("spare");

    auto style = new StyleFor!Button;
    style.template_ = look;
    style.content = "Yes";
    style.when(b => b.isMouseOver).content = 7;
    w.window.styles.add(style);

    auto button = new Button;
    w.window.content = button;
    w.window.updateLayout();

    string shown(string name)
    {
        auto presenter = button.part!ContentPresenter(name);
        return presenter.visualChildCount ? (cast(TextBlock) presenter.visualChild(0)).text : null;
    }

    button.fontSize = 20;
    assert(shown("sign") == "!" && shown("size") == "20");
    assert(shown("content") == "Yes" && shown("spare") is null);

    w.platform.host.onMouseMove(1, 1);
    assert(shown("content") == "7");
    button.content = "No";
    assert(shown("content") == "No");
}

unittest
{
    // Whoever hears of the old content leaving may put in something else: what is
    // there in the end is shown, and only that.
    auto w = makeWindow();
    auto button = new Button;
    auto first = new Leaver;
    auto second = new Element;
    auto third = new Element;
    button.template_ = framedLook();
    button.content = first;
    w.window.content = button;
    w.window.updateLayout();

    first.left = { button.content = third; };
    button.content = second;

    auto presenter = button.part!ContentPresenter("presenter");
    assert(button.content == third && third.parent is button && third.visualParent is presenter);
    assert(presenter.visualChildCount == 1 && presenter.visualChild(0) is third);
    assert(second.parent is null && second.visualParent is null && first.parent is null);

    // Taken out by its own hand it is out of both.
    third.detach();
    assert(button.content.empty && presenter.visualChildCount == 0 && third.visualParent is null);

    // What is refused changes nothing.
    button.content = second;
    try
    {
        button.content = w.window;
        assert(false);
    }
    catch (ElementParentException e)
    {
    }
    assert(button.content == second && second.visualParent is presenter);
}

version (unittest)
{
    /// What is on a button, written and bound in markup.
    private static class Bound : ContentControl
    {
        StackPanel buttons;
        Button first, second, third;

        this()
        {
            mixin(JuiceCompiler.loadFromText(
                `Bound {
                     StackPanel => buttons {
                         Button => first { content: "One" }
                         Button => second { content: @first.content }
                         Button => third { content: @first.fontSize }
                     }
                 }`,
                "t.juice", __LINE__));
        }
    }
}

unittest
{
    auto page = new Bound;
    assert(page.second.content == "One");
    page.first.content = "Two";
    assert(page.second.content == "Two");
    page.first.fontSize = 33;
    assert(page.third.content == 33);
}
