module cherry.ui.controls.scrollviewer;

/*
 * A module constructor here is safe for the reason stackpanel.d's banner spells
 * out: the imports of this package run one way.
 */

import cherry.core.property;
import cherry.core.rtti;
import cherry.core.value;
import cherry.platform : systemWheelStep;
import cherry.platform.render : Point, Rect, Size;
import cherry.ui.controls.content;
import cherry.ui.controls.scrollbar;
import cherry.ui.controls.scrollpresenter;
import cherry.ui.controls.stackpanel : Orientation;
import cherry.ui.element;
import cherry.ui.event;
import cherry.ui.input;

import std.math.algebraic : abs;

/// Whether something can be scrolled in one direction, and when the scroll bar for it
/// is there.
enum ScrollBarMode
{
    /// It cannot.  The content gets the room there is and has to make do with it: a text
    /// is wrapped.
    off,

    /// It can, but there is no scroll bar.
    hidden,

    /// The scroll bar is there while the content is too large.
    asNeeded,

    /// The scroll bar is always there.
    always
}

/**
 * Shows a part of something larger than itself, and lets the user go to the others.
 *
 * ---
 * ScrollViewer {
 *     StackPanel {
 *         Button { content: "First" }
 *         Button { content: "Second" }
 *     }
 * }
 * ---
 *
 * **It is all in one place.** `offset` is what is at the upper left corner, in pixels
 * from that of the content; whatever scrolls, the wheel, a scroll bar or the program,
 * does it by changing that.  What is inside knows nothing about it.
 *
 * **What it looks like is up to its template**, and the theme has one.  There has to be a
 * ScrollPresenter in it for the content, or nothing scrolls.  The scroll bars follow by
 * bindings, and what the user does with one comes back by itself, so they need no names:
 * ---
 * Template {
 *     target: ScrollViewer,
 *
 *     Grid {
 *         ScrollPresenter { margin: @padding }
 *
 *         ScrollBar {
 *             horizontalAlignment: "right",
 *             visible: @isVerticalBarShown,
 *             maximum: @{ extent.height - viewport.height },
 *             viewport: @{ viewport.height },
 *             value: @{ offset.y }
 *         }
 *     }
 * }
 * ---
 * Scroll bars that lie over the content, as here, cost nothing when they come and go.
 * Beside it they take room from it, and all of it has to be measured again.
 *
 * **The keyboard** scrolls it from anywhere inside: the arrows by a line, Page Up and
 * Page Down by what is seen at once, Home and End to where it begins and ends.  It gets
 * the keyboard itself by a click on something that has no use for it, but Tab passes it
 * by.  If there is nothing in it that Tab stops on, a long text for one, set `isTabStop`,
 * or those who have no mouse cannot read on.
 *
 * It scrolls only if it is smaller than its content, and so not in a StackPanel, where
 * everything is as high as it wants to be.
 */
class ScrollViewer : ContentControl
{
    shared static this()
    {
        PropertyMetadata offsetMeta;
        offsetMeta.defaultValue = Value(Point(0, 0));
        offsetMeta.onCoerceValue = &withinExtent;
        offsetMeta.onPropertyChanged ~= &offsetChanged;

        offsetProperty = Property.register("offset",
            getRtti!Point(), getRtti!ScrollViewer(), offsetMeta, &isPlace);

        PropertyMetadata sizeMeta;
        sizeMeta.defaultValue = Value(Size(0, 0));

        extentKey = Property.registerReadOnly("extent",
            getRtti!Size(), getRtti!ScrollViewer(), sizeMeta);
        viewportKey = Property.registerReadOnly("viewport",
            getRtti!Size(), getRtti!ScrollViewer(), sizeMeta);

        // Down, as nearly everything that is too long is read.
        PropertyMetadata downMeta;
        downMeta.defaultValue = Value(ScrollBarMode.asNeeded);
        downMeta.affectsMeasure = true;
        downMeta.onPropertyChanged ~= &modeChanged;

        verticalBarProperty = Property.register("verticalBar",
            getRtti!ScrollBarMode(), getRtti!ScrollViewer(), downMeta);

        PropertyMetadata acrossMeta;
        acrossMeta.defaultValue = Value(ScrollBarMode.off);
        acrossMeta.affectsMeasure = true;
        acrossMeta.onPropertyChanged ~= &modeChanged;

        horizontalBarProperty = Property.register("horizontalBar",
            getRtti!ScrollBarMode(), getRtti!ScrollViewer(), acrossMeta);

        PropertyMetadata shownMeta;
        shownMeta.defaultValue = Value(false);

        isVerticalBarShownKey = Property.registerReadOnly("isVerticalBarShown",
            getRtti!bool(), getRtti!ScrollViewer(), shownMeta);
        isHorizontalBarShownKey = Property.registerReadOnly("isHorizontalBarShown",
            getRtti!bool(), getRtti!ScrollViewer(), shownMeta);

        PropertyMetadata tabStopMeta;
        tabStopMeta.defaultValue = Value(false);
        isTabStopProperty.overrideMetadata(getRtti!ScrollViewer(), tabStopMeta);

        ScrollBar.scrollEvent.registerClassHandler(getRtti!ScrollViewer(), &barScrolled);
    }

    static immutable(Property) offsetProperty;
    static immutable(Property) verticalBarProperty;
    static immutable(Property) horizontalBarProperty;

   /**
    * What is at the upper left corner, counted from the one of the content.
    *
    * It is never beyond the end of the content.  What was assigned is not forgotten,
    * though: it takes effect when there is as much to scroll, so an offset can be
    * assigned before the content is there.  An infinite one is always the end, also when
    * the content grows, until somebody scrolls away from it:
    * ---
    * log.offset = Point(0, float.infinity);
    * ---
    *
    * Bound one way it is only ever where its source says, and the user cannot scroll.
    */
    @property Point offset() const
    {
        return getValue(offsetProperty).get!Point;
    }

    /// ditto
    @property void offset(Point value)
    {
        setValue(offsetProperty, Value(value));
    }

   /**
    * How large the content is, and how much of it is seen at once.  Both are those of the
    * last layout.
    */
    static @property immutable(Property) extentProperty() pure nothrow
    {
        return extentKey.property;
    }

    /// ditto
    @property Size extent() const
    {
        return getValue(extentProperty).get!Size;
    }

    /// ditto
    static @property immutable(Property) viewportProperty() pure nothrow
    {
        return viewportKey.property;
    }

    /// ditto
    @property Size viewport() const
    {
        return getValue(viewportProperty).get!Size;
    }

   /**
    * Whether the content can be scrolled up and down, and when there is a scroll bar for
    * that: as needed, unless something else is said.
    */
    @property ScrollBarMode verticalBar() const
    {
        return getValue(verticalBarProperty).get!ScrollBarMode;
    }

    /// ditto
    @property void verticalBar(ScrollBarMode value)
    {
        setValue(verticalBarProperty, Value(value));
    }

   /**
    * The same for left and right, where it is off unless something else is said: a text
    * that has to be scrolled to the side to read every line of it is no pleasure.
    */
    @property ScrollBarMode horizontalBar() const
    {
        return getValue(horizontalBarProperty).get!ScrollBarMode;
    }

    /// ditto
    @property void horizontalBar(ScrollBarMode value)
    {
        setValue(horizontalBarProperty, Value(value));
    }

    /// Whether there is to be a scroll bar now, which is for the template to go by.
    static @property immutable(Property) isVerticalBarShownProperty() pure nothrow
    {
        return isVerticalBarShownKey.property;
    }

    /// ditto
    @property bool isVerticalBarShown() const
    {
        return getValue(isVerticalBarShownProperty).get!bool;
    }

    /// ditto
    static @property immutable(Property) isHorizontalBarShownProperty() pure nothrow
    {
        return isHorizontalBarShownKey.property;
    }

    /// ditto
    @property bool isHorizontalBarShown() const
    {
        return getValue(isHorizontalBarShownProperty).get!bool;
    }

protected:
    override void onTemplateRemoved()
    {
        if (_presenter !is null)
        {
            _presenter.onSettled = null;
            _presenter.onScrollTo = null;
        }

        _presenter = null;
        super.onTemplateRemoved();
    }

    override void onTemplateApplied()
    {
        _presenter = findPart((ScrollPresenter p) => true);

        if (_presenter !is null)
        {
            _presenter.onSettled = &settle;
            _presenter.onScrollTo = &show;
            _presenter.offset = offset;
        }
        else
            settle(Size(0, 0), Size(0, 0));

        super.onTemplateApplied();
    }

   /**
    * Measures the template, and decides which of the scroll bars are to be there.
    *
    * It starts with those there were the last time.  Mostly they are right, and then the
    * content is measured once: where scroll bars take room from it, trying without them
    * first would measure everything twice at every change.
    *
    * After that they can only become more.  One that was taken away because the content
    * fits beside it, and is needed without it, would come and go for ever.
    */
    override Size measureOverride(Size availableSize)
    {
        if (_presenter is null)
            return super.measureOverride(availableSize);

        _presenter.letGrow(horizontalBar != ScrollBarMode.off, verticalBar != ScrollBarMode.off);

        for (bool isFirst = true; ; isFirst = false)
        {
            immutable wanted = super.measureOverride(availableSize);

            immutable extent = _presenter.extent;
            immutable room = _presenter.offered;

            bool down = isNeeded(verticalBar, extent.height, room.height);
            bool across = isNeeded(horizontalBar, extent.width, room.width);

            if (!isFirst)
            {
                down |= isVerticalBarShown;
                across |= isHorizontalBarShown;
            }
            else if (areForEachOther(extent, availableSize))
                down = across = false;

            if (down == isVerticalBarShown && across == isHorizontalBarShown)
                return wanted;

            setValue(isVerticalBarShownKey, Value(down));
            setValue(isHorizontalBarShownKey, Value(across));
        }
    }

    override void handleMouseWheel(RoutedEventArgs args)
    {
        super.handleMouseWheel(args);

        auto wheel = cast(MouseWheelEventArgs) args;

        // With Ctrl it is for making things larger and smaller, and so is a pinch on a
        // touchpad, which looks the same from here.
        if (wheel is null || wheel.modifiers & ModifierKeys.control)
            return;

        // A wheel turns one way only, and Shift is how to go to the side with it.
        immutable isTurned = (wheel.modifiers & ModifierKeys.shift) && wheel.deltaX == 0;
        immutable across = isTurned ? wheel.deltaY : wheel.deltaX;
        immutable down = isTurned ? 0 : wheel.deltaY;

        immutable step = systemWheelStep();
        immutable seen = viewport;

        // What does not scroll any further leaves it to whatever it is in.
        if (scrollBy(across * notch(step.chars, seen.width), down * notch(step.lines, seen.height)))
            args.handled = true;
    }

    override void handleMouseDown(RoutedEventArgs args)
    {
        super.handleMouseDown(args);

        auto mouse = cast(MouseEventArgs) args;

        // Whoever clicks on it expects the keys to scroll it.  One that shows everything
        // leaves that to whatever it is in.
        if (mouse !is null && mouse.button == MouseButton.left && farthest != Point(0, 0) && focus())
            args.handled = true;
    }

    override void handleKeyDown(RoutedEventArgs args)
    {
        super.handleKeyDown(args);

        // As with the wheel, a key that has nothing left to do here is for whatever this
        // is in.
        auto pressed = cast(KeyEventArgs) args;
        if (pressed !is null && scrollBy(pressed.key, pressed.modifiers))
            args.handled = true;
    }

private:
    bool scrollBy(Key key, ModifierKeys modifiers)
    {
        immutable isEnd = key == Key.home || key == Key.end;

        // Many are used to Ctrl with these two.  All the others mean something else with
        // it, if they mean anything.
        if (modifiers != ModifierKeys.none && !(isEnd && modifiers == ModifierKeys.control))
            return false;

        immutable seen = viewport;

        // Along the content, which is down, unless it can only go to the side.
        bool scrollAlong(float pages)
        {
            return verticalBar != ScrollBarMode.off ? scrollBy(0, pages * seen.height)
                                                    : scrollBy(pages * seen.width, 0);
        }

        switch (key)
        {
            case Key.left:     return scrollBy(-notch(1, seen.width), 0);
            case Key.right:    return scrollBy(notch(1, seen.width), 0);
            case Key.up:       return scrollBy(0, -notch(1, seen.height));
            case Key.down:     return scrollBy(0, notch(1, seen.height));
            case Key.pageUp:   return scrollAlong(-1);
            case Key.pageDown: return scrollAlong(1);
            case Key.home:     return scrollAlong(-float.infinity);
            case Key.end:      return scrollAlong(float.infinity);
            default:           return false;
        }
    }

    /// Goes the shortest way to a part of the content.
    void show(Rect region)
    {
        static float distance(float start, float length, float from, float seen)
        {
            immutable toStart = start - from;
            immutable toEnd = start + length - (from + seen);

            // All of it is there, or as much as there is room for.
            if (toStart >= 0 && toEnd <= 0 || toStart <= 0 && toEnd >= 0)
                return 0;

            return abs(toStart) < abs(toEnd) ? toStart : toEnd;
        }

        immutable from = offset;
        immutable seen = viewport;

        scrollBy(distance(region.x, region.width, from.x, seen.width),
                 distance(region.y, region.height, from.y, seen.height));
    }

    /// How far one notch goes, and never so far that something is passed over unseen.  A
    /// whole page is a very large number of lines.
    static float notch(uint lines, float seen)
    {
        immutable distance = lines * line;
        return distance < seen ? distance : seen;
    }

   /*
    * Scrolls by so much, or as far as there is, and says whether that was anywhere.
    *
    * Held to the limits here and not left to the property, which would remember how far
    * beyond them it was to go, and go there when the content grows.
    */
    bool scrollBy(float across, float down)
    {
        immutable from = offset;
        immutable last = farthest;
        immutable to = Point(within(from.x + across, last.x), within(from.y + down, last.y));

        if (to == from)
            return false;

        // It may follow something else, and then it does not go anywhere by itself.
        offerValue(offsetProperty, Value(to));
        return offset != from;
    }

    /// The offset that shows the end of the content.
    @property Point farthest() const
    {
        static float left(ScrollBarMode mode, float all, float seen)
        {
            return mode != ScrollBarMode.off && all > seen ? all - seen : 0;
        }

        immutable all = extent;
        immutable seen = viewport;

        return Point(left(horizontalBar, all.width, seen.width),
                     left(verticalBar, all.height, seen.height));
    }

    static float within(float where, float last) pure nothrow @nogc
    {
        return !(where > 0) ? 0 : where < last ? where : last;
    }

    static bool isNeeded(ScrollBarMode mode, float all, float room) pure nothrow @nogc
    {
        // Something as large as its content has been given what it asked for, and that has
        // gone through a few sums on the way.
        enum tolerance = 0.01f;

        return mode == ScrollBarMode.always
            || mode == ScrollBarMode.asNeeded && all > room + tolerance;
    }

    /// Whether each of the scroll bars may be there only because of the room that the other
    /// one takes, so that both can go.
    bool areForEachOther(Size extent, Size room) const
    {
        return isVerticalBarShown && verticalBar == ScrollBarMode.asNeeded
            && isHorizontalBarShown && horizontalBar == ScrollBarMode.asNeeded
            && extent.width <= room.width && extent.height <= room.height;
    }

    void settle(Size extent, Size viewport)
    {
        if (extent == this.extent && viewport == this.viewport)
            return;

        setValue(extentKey, Value(extent));
        setValue(viewportKey, Value(viewport));
        coerceValue(offsetProperty);
    }

    static Value withinExtent(Object obj, Value value)
    {
        immutable wanted = value.get!Point;
        immutable last = (cast(ScrollViewer) obj).farthest;

        return Value(Point(within(wanted.x, last.x), within(wanted.y, last.y)));
    }

    static void offsetChanged(const(Object) obj, const(Value), const(Value))
    {
        auto viewer = cast(ScrollViewer) cast() obj;

        if (viewer !is null && viewer._presenter !is null)
            viewer._presenter.offset = viewer.offset;
    }

    static void modeChanged(const(Object) obj, const(Value), const(Value))
    {
        if (auto viewer = cast(ScrollViewer) cast() obj)
            viewer.coerceValue(offsetProperty);
    }

    static void barScrolled(Element sender, RoutedEventArgs args)
    {
        auto viewer = cast(ScrollViewer) sender;
        auto bar = cast(ScrollBar) args.originalSource;

        // One that is in the content scrolls something else.
        if (bar is null || bar.templateOwner !is viewer)
            return;

        args.handled = true;

        immutable where = (cast(ScrollEventArgs) args).value;
        immutable from = viewer.offset;

        viewer.offerValue(offsetProperty,
                          Value(bar.orientation == Orientation.vertical ? Point(from.x, where)
                                                                        : Point(where, from.y)));
    }

    static bool isPlace(const(Value) value)
    {
        immutable where = value.get!Point;
        return where.x == where.x && where.y == where.y;
    }

    // A line of text, more or less; what an arrow of a scroll bar goes as well.
    enum line = 16.0f;

    static immutable(ReadOnlyPropertyKey) extentKey;
    static immutable(ReadOnlyPropertyKey) viewportKey;
    static immutable(ReadOnlyPropertyKey) isVerticalBarShownKey;
    static immutable(ReadOnlyPropertyKey) isHorizontalBarShownKey;

    ScrollPresenter _presenter;
}
