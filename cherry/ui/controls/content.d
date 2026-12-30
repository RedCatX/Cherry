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
import cherry.ui.controls.control;
import cherry.ui.element;

/**
 * A control that holds a single element: a window, a button, and whatever else
 * is a frame around something the caller puts into it.
 *
 * **One element, and that is the point.** Several children need somebody to say
 * how they share the room, and saying it is what a Panel is for; a control with
 * content gives all of its room, less the border and the padding, to the one
 * thing in it.  To show several, make the content a panel.
 *
 * In markup it is the default property, so the element is written right into
 * the control -- as `content: StackPanel { ... }` it means the same:
 * ---
 * Window {
 *     StackPanel {
 *         Button { text: "Yes" }
 *         Button { text: "No" }
 *     }
 * }
 * ---
 *
 * **The content is an Element, not any object at all**, which is where this
 * stops short of WPF.  Showing a string or a piece of data takes a template to
 * turn it into elements, and there are none yet.
 */
@juiceContent("content")
class ContentControl : Control
{
   /**
    * The element inside, or null for none.
    *
    * Assigning one replaces the one that was there, which is then free to go
    * somewhere else; assigning null leaves the control empty.  `detach()` on the
    * content does the same as that.
    *
    * Final, so that everything a control does about its content is said in one
    * place and a derived class does not end up with a second one beside it.
    *
    * Throws: ElementParentException when the element already has a parent, or
    * when it is this control or one it is inside of.  What was in the control
    * then stays where it is.
    */
    final @property inout(Element) content() inout pure nothrow @safe @nogc
    {
        return _content;
    }

    /// ditto
    final @property void content(Element value)
    {
        if (value is _content)
            return;

        // The one step that can refuse, and so the first.
        if (value !is null)
            adoptChild(value);

        auto old = _content;

        _content = value;

        // A new array every time: somebody may still be walking the old one.
        _children = value is null ? null : [value];

        if (old !is null)
        {
            releaseChild(old);
            invalidateMeasure();
        }

        // Telling them goes last, because it runs somebody else's code, and that
        // may well change the content again -- in which case the element that
        // was on its way in is already out, and has nothing to be told.
        if (old !is null)
            announceDetached(old);
        if (value !is null && value is _content)
            announceAttached(value);
    }

    /// The content as the tree sees it; see Element.logicalChildren.
    override @property ChildrenView logicalChildren()
    {
        return ChildrenView(_children);
    }

    /// ditto
    override @property size_t childCount() const pure nothrow @nogc
    {
        return _content is null ? 0 : 1;
    }

protected:
    override void detachChild(Element child)
    {
        assert(child is _content);
        content = null;
    }

private:
    Element   _content;
    // The content again, as the array logicalChildren hands out, so that
    // walking the tree allocates nothing.
    Element[] _children;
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

    assert(control.content is null);
    assert(control.childCount == 0 && control.logicalChildren.empty);

    control.content = a;
    assert(control.content is a);
    assert(a.parent is control && a.logicalParent is control && a.visualParent is control);
    assert(control.childCount == 1 && control.childAt(0) is a);
    assert(control.visualChildCount == 1 && control.visualChild(0) is a);
    assert(control.descendants.equal!"a is b"([a]));

    // One at a time: the second takes the place of the first.
    auto before = control.logicalChildren;
    control.content = b;
    assert(control.content is b && b.parent is control);
    assert(a.parent is null, "and the first is free to go elsewhere");
    assert(control.childCount == 1);
    assert(before.length == 1 && before[0] is a, "a view already taken does not change");

    b.detach();
    assert(control.content is null && b.parent is null);
    assert(control.childCount == 0 && control.logicalChildren.empty);

    control.content = a;
    control.content = null;
    assert(control.content is null && a.parent is null);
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

    assert(outer.content is inner && inner.content is leaf);
    assert(leaf.parent is inner && inner.parent is outer && outer.parent is null);

    // Nor does another kind of container on the way hide the cycle.
    auto between = new TestContainer;
    auto lowest = new ContentControl;
    inner.content = between;
    between.children.add(lowest);
    assertThrown!ElementParentException(lowest.content = outer);
    assertThrown!ElementParentException(between.children.add(outer));
    assert(lowest.content is null);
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
    assert(control.content is null && shy.parent is null);

    auto stubborn = new Stubborn;
    auto rival = new Told;
    stubborn.home = control;
    control.content = stubborn;
    control.content = rival;

    assert(control.content is stubborn && stubborn.parent is control);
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
    assert(control.content is null && box.parent is null);
}
