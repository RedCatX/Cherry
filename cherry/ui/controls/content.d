module cherry.ui.controls.content;

/*
 * This module must not import cherry.ui.window or cherry.ui.testing, not even
 * from a unittest, and neither may control.d.
 *
 * Window is a ContentControl, so window.d imports this module, and through it
 * control.d.  window.d and control.d each have a module constructor, and an
 * import from here back to the window would put both into one cycle -- which D
 * answers by aborting the binary before main().  The tests that need a window
 * live next door, in content_test.d and control_test.d, which nothing imports.
 */

import cherry.core.juice.convert : juiceContent;
import cherry.core.obj : ValueOrigin;
import cherry.core.property;
import cherry.core.rtti;
import cherry.core.value;
import cherry.ui.controls.contentpresenter;
import cherry.ui.controls.control;
import cherry.ui.element;

/**
 * A control that holds a single thing: a window, a button, and whatever else is
 * a frame around something the caller puts into it.
 *
 * **One thing, and that is the point.** Several children need somebody to say
 * how they share the room, and saying it is what a Panel is for; a control with
 * content gives all of its room, less the border and the padding, to the one
 * thing in it.  To show several, make the content a panel.
 *
 * **It can be anything at all.** An element is shown as it is, and becomes the
 * child of the control.  For everything else there is a text that says what it
 * is, which for a string is the string.
 *
 * In markup it is the default property, so an element is written right into the
 * control -- as `content: StackPanel { ... }` it means the same:
 * ---
 * Window {
 *     StackPanel {
 *         Button { content: "Yes" }
 *         Button { content: "No" }
 *     }
 * }
 * ---
 *
 * Where the content is shown is up to the template: in its ContentPresenter, and
 * nowhere if it has none.  Without a template the control does it.
 */
@juiceContent("content")
class ContentControl : Control
{
    shared static this()
    {
        contentProperty = Property.register("content", getRtti!Value(),
            getRtti!ContentControl(), contentMetadata(&fittingContent, &contentChanged));
    }

    static immutable(Property) contentProperty;

   /**
    * What is in the control, or an empty Value for nothing.
    *
    * An element that is assigned replaces the one that was there, which is then
    * free to go somewhere else; null leaves the control empty.  `detach()` on an
    * element in it does the same as that.
    *
    * Throws: ElementParentException when it is an element that already has a
    * parent, or when it is this control or one it is inside of.  What was in the
    * control then stays where it is.
    */
    final @property Value content() const
    {
        return getValue(contentProperty);
    }

    /// ditto
    final @property void content(T)(T value)
    {
        setValue(contentProperty, contentOf(value));
    }

    /// The content as the tree sees it, if it is an element; see
    /// Element.logicalChildren.
    override @property ChildrenView logicalChildren()
    {
        return _content.has(Link.logical) ? _content.view : ChildrenView.init;
    }

    /// ditto
    override @property size_t childCount() const pure nothrow @nogc
    {
        return _content.has(Link.logical) ? 1 : 0;
    }

    /// The part at the top of the template, or without one the content or the text
    /// that stands for it.
    override @property ChildrenView visualChildren()
    {
        if (isTemplated)
            return super.visualChildren;

        return _content.has(Link.visual) ? _content.view : ChildrenView.init;
    }

protected:
    override void detachChild(Element child)
    {
        content = null;
    }

    override void onTemplateRemoved()
    {
        super.onTemplateRemoved();

        // The content comes out before the parts around it go, and so stays in
        // the window all the while, with the keyboard if it has it.
        auto former = _presenter;
        _presenter = null;

        if (former !is null)
            former.clearValue(ContentPresenter.contentProperty, ValueOrigin.template_);

        keepContent(false);
    }

    override void onTemplateApplied()
    {
        super.onTemplateApplied();

        // One that the template has given something else to show is for that.
        _presenter = findPart((ContentPresenter p) =>
            p.valueOrigin(ContentPresenter.contentProperty) == ValueOrigin.default_);

        settleContent();
    }

private:
    static Value fittingContent(Object obj, Value value)
    {
        value = checkedContent(value);

        auto control = cast(ContentControl) obj;
        auto element = elementIn(value);

        if (element !is null && element !is control._content.element)
            control.verifyAdoptable(element);

        return value;
    }

    static void contentChanged(const(Object) obj, const(Value) oldValue, const(Value) newValue)
    {
        if (auto control = cast(ContentControl) cast() obj)
            control.settleContent();
    }

   /*
    * Brings everybody in line with the content there is now.  It does not go by
    * what has just changed: whoever hears of a child that comes or goes may have
    * changed it again.
    */
    void settleContent()
    {
        // An element that is leaving is taken out of the presenter first.  It is
        // shown there because it is in here.
        if (_presenter !is null && _content.count && _content.element !is elementIn(content))
            present(Value.init);

        // A template that is still to be built will have somewhere to show it.
        keepContent(!isTemplated && template_ is null);

        if (_presenter !is null)
            present(content);
    }

    /// Has the content for a child, if it is an element, and shows it as well or
    /// leaves that to others.
    void keepContent(bool shown)
    {
        auto value = content;

        if (auto element = elementIn(value))
            replaceChild(_content, element, shown ? Link.both : Link.logical);
        else
            replaceChild(_content, shown ? labelFor(value, _content.element, this) : null, Link.visual);
    }

    void present(Value value)
    {
        _presenter.setValue(ContentPresenter.contentProperty, ValueOrigin.template_, value);
    }

    // The element that is the content, or the text that stands for it.  With a
    // template it is there only if it is an element, and somebody else shows it.
    OnlyChild        _content;
    ContentPresenter _presenter;
}

version (unittest)
{
    import cherry.platform.render : Point, Rect, Size, Thickness;

    import std.algorithm.comparison : equal;
    import std.exception : assertThrown;

   /// A child with a size of its own, pinned to the near corner.
    private static class Box : Element
    {
        this(float w, float h)
        {
            width = w;
            height = h;
            horizontalAlignment = HorizontalAlignment.left;
            verticalAlignment = VerticalAlignment.top;
        }
    }

   /// Writes down what it is told about joining and leaving a tree.
    private static class Told : Element
    {
        string[] log;

        protected override void onAttached(Element parent)
        {
            assert(this.parent is parent, "told after the fact, not before it");
            log ~= "in";
        }

        protected override void onDetached(Element oldParent)
        {
            assert(parent is null);
            log ~= "out";
        }
    }

    private void layOut(Element root, Size room)
    {
        root.measure(room);
        root.arrange(Rect(0, 0, room.width, room.height));
    }
}

unittest
{
    // The content is the child: whatever walks the tree finds it, and it finds
    // its way up.
    auto control = new ContentControl;
    auto a = new Element;
    auto b = new Element;

    assert(control.content.empty);
    assert(control.childCount == 0 && control.logicalChildren.empty);

    control.content = a;
    assert(control.content == a);
    assert(a.parent is control && a.logicalParent is control && a.visualParent is control);
    assert(control.childCount == 1 && control.childAt(0) is a);
    assert(control.visualChildCount == 1 && control.visualChild(0) is a);
    assert(control.descendants.equal!"a is b"([a]));

    // One at a time: the second takes the place of the first.
    auto before = control.logicalChildren;
    control.content = b;
    assert(control.content == b && b.parent is control);
    assert(a.parent is null, "and the first is free to go elsewhere");
    assert(control.childCount == 1);
    assert(before.length == 1 && before[0] is a, "a view already taken does not change");

    b.detach();
    assert(control.content.empty && b.parent is null);
    assert(control.childCount == 0 && control.logicalChildren.empty);

    control.content = a;
    control.content = null;
    assert(control.content.empty && a.parent is null);
}

unittest
{
    // One element, one parent, and no cycles -- the rules a panel has, kept by
    // the same code.  A refusal leaves everything as it was.
    auto outer = new ContentControl;
    auto inner = new ContentControl;
    auto leaf = new Element;

    outer.content = inner;
    inner.content = leaf;

    assertThrown!ElementParentException(inner.content = inner);
    assertThrown!ElementParentException(inner.content = outer);
    assertThrown!ElementParentException(outer.content = leaf);

    assert(outer.content == inner && inner.content == leaf);
    assert(leaf.parent is inner && inner.parent is outer && outer.parent is null);

    // Nor does another kind of container on the way hide the cycle.
    auto between = new TestContainer;
    auto lowest = new ContentControl;
    inner.content = between;
    between.children.add(lowest);
    assertThrown!ElementParentException(lowest.content = outer);
    assertThrown!ElementParentException(between.children.add(outer));
    assert(lowest.content.empty);
}

unittest
{
    // The content hears about every way in and out, once each.
    auto control = new ContentControl;
    auto a = new Told;
    auto b = new Told;

    control.content = a;
    control.content = a;
    assert(a.log == ["in"], "the same content again is no change");

    control.content = b;
    assert(a.log == ["in", "out"] && b.log == ["in"]);

    b.detach();
    assert(b.log == ["in", "out"]);

    control.content = null;
    assert(b.log == ["in", "out"], "nothing there, nothing to tell");
}

unittest
{
    // An element told that it is in, or out, may change the content at once.
    static class Shy : Element
    {
        protected override void onAttached(Element parent) { detach(); }
    }

    static class Stubborn : Told
    {
        ContentControl home;

        protected override void onDetached(Element oldParent)
        {
            super.onDetached(oldParent);
            home.content = this;
        }
    }

    auto control = new ContentControl;
    auto shy = new Shy;

    control.content = shy;
    assert(control.content.empty && shy.parent is null);

    auto stubborn = new Stubborn;
    auto rival = new Told;
    stubborn.home = control;
    control.content = stubborn;
    control.content = rival;

    assert(control.content == stubborn && stubborn.parent is control);
    assert(rival.parent is null);
    assert(rival.log == ["out"], "in and out again before anybody could say so");
}

unittest
{
    // The border and the padding both take room away from the content, and the
    // control asks its parent for the content plus the two of them.
    auto control = new ContentControl;
    control.borderThickness = Thickness(2);
    control.padding = Thickness(10, 5);

    auto box = new Box(40, 20);
    control.content = box;

    control.measure(Size(500, 400));
    assert(control.desiredSize == Size(40 + 24, 20 + 14),
           "ten of padding and two of border on each side, and the box between them");

    control.arrange(Rect(0, 0, 500, 400));
    assert(box.arrangedRect == Rect(12, 7, 40, 20),
           "in by the border and the padding, and no further");
    assert(control.hitTest(Point(20, 10)) is box, "and the mouse finds it there");

    // And with neither, it gives the content all it has.
    auto bare = new ContentControl;
    auto filling = new Element;
    bare.content = filling;
    layOut(bare, Size(500, 400));
    assert(filling.arrangedRect == Rect(0, 0, 500, 400));
}

unittest
{
    // Where the content goes in the room there is: all of it, or as much as it
    // asked for at one side or in the middle.  Its margin is part of what it
    // asked for.
    static class Sized : Element
    {
        protected override Size measureOverride(Size availableSize) { return Size(40, 20); }
    }

    auto control = new ContentControl;
    auto inside = new Sized;
    control.padding = Thickness(10);
    control.content = inside;

    void placed(HorizontalAlignment across, VerticalAlignment down, Rect expected)
    {
        control.horizontalContentAlignment = across;
        control.verticalContentAlignment = down;
        layOut(control, Size(120, 80));
        assert(inside.arrangedRect == expected);
    }

    placed(HorizontalAlignment.stretch, VerticalAlignment.stretch, Rect(10, 10, 100, 60));
    placed(HorizontalAlignment.left, VerticalAlignment.top, Rect(10, 10, 40, 20));
    placed(HorizontalAlignment.center, VerticalAlignment.center, Rect(40, 30, 40, 20));
    placed(HorizontalAlignment.right, VerticalAlignment.bottom, Rect(70, 50, 40, 20));
    placed(HorizontalAlignment.stretch, VerticalAlignment.bottom, Rect(10, 50, 100, 20));

    inside.margin = Thickness(4, 0, 0, 0);
    placed(HorizontalAlignment.right, VerticalAlignment.top, Rect(70, 10, 40, 20));

    // Its own alignment has a say only within what it is given.
    inside.margin = Thickness.init;
    inside.horizontalAlignment = HorizontalAlignment.left;
    placed(HorizontalAlignment.right, VerticalAlignment.top, Rect(70, 10, 40, 20));
    placed(HorizontalAlignment.stretch, VerticalAlignment.top, Rect(10, 10, 40, 20));

    // With less room than it asked for there is nothing to place: it starts at
    // the near corner and what does not fit is cut off.
    inside.horizontalAlignment = HorizontalAlignment.stretch;
    control.horizontalContentAlignment = HorizontalAlignment.center;
    layOut(control, Size(40, 80));
    assert(inside.arrangedRect.x == 10);
}

unittest
{
    // Changing the content changes what the control costs, with nobody asking.
    auto control = new ContentControl;
    auto wide = new Box(200, 20);
    auto tall = new Box(30, 90);

    layOut(control, Size(500, 400));
    assert(control.isMeasureValid && control.desiredSize == Size(0, 0));

    control.content = wide;
    assert(!control.isMeasureValid && !wide.isMeasureValid);
    layOut(control, Size(500, 400));
    assert(control.desiredSize == Size(200, 20));

    control.content = tall;
    assert(!control.isMeasureValid);
    assert(!wide.isMeasureValid, "what left has to be measured again wherever it goes");
    layOut(control, Size(500, 400));
    assert(control.desiredSize == Size(30, 90));

    control.content = null;
    assert(!control.isMeasureValid);
    layOut(control, Size(500, 400));
    assert(control.desiredSize == Size(0, 0));

    control.content = null;
    assert(control.isMeasureValid, "and clearing nothing changes nothing");
}

unittest
{
    // A handler run by arranging the content takes the content out.  The pass
    // goes on over what it started with.
    import cherry.ui.event : RoutedEventArgs;

    auto control = new ContentControl;
    auto box = new Box(40, 20);
    control.content = box;

    box.onSizeChanged ~= (Element sender, RoutedEventArgs args) { control.content = null; };

    layOut(control, Size(100, 100));
    assert(control.content.empty && box.parent is null);
}
