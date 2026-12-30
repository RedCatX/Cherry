module cherry.ui.controls.scrollpresenter;

/*
 * A module constructor here is safe for the reason stackpanel.d's banner spells
 * out: the imports of this package run one way.  scrollviewer.d imports this module,
 * and so it may not be imported from here.
 */

import cherry.platform.render : Point, Rect, Size;
import cherry.ui.controls.contentpresenter;
import cherry.ui.element;

/**
 * The place in the template of a ScrollViewer where the content goes: a window onto it,
 * as large as the template makes it, behind which the content can be moved.
 *
 * It lets the content be as large as it likes, shows the part of it that the scroll
 * viewer has scrolled to, and cuts off the rest.  Nothing has to be said about it but
 * where it is:
 * ---
 * ScrollPresenter { margin: @padding }
 * ---
 * Anywhere else it is a ContentPresenter that shows no more than fits.
 */
class ScrollPresenter : ContentPresenter
{
    this()
    {
        clipToBounds = true;
    }

package:
   /// Whether the content may be wider, or higher, than what is seen of it.
    void letGrow(bool across, bool down)
    {
        if (across == _growsAcross && down == _growsDown)
            return;

        _growsAcross = across;
        _growsDown = down;
        invalidateMeasure();
    }

    /// How large the content wants to be, by the last measure.
    @property Size extent() const pure nothrow @nogc
    {
        return _extent;
    }

    /// How much room there was for it then.  It may be infinite.
    @property Size offered() const pure nothrow @nogc
    {
        return _offered;
    }

    /// The place in the content that is at the corner.
    @property void offset(Point value)
    {
        if (value == _offset)
            return;

        _offset = value;
        invalidateArrange();
    }

   /**
    * Is told how large the content is and how much of it is seen, as soon as that is
    * settled and before the content gets its place: it may still set another offset.
    */
    void delegate(Size extent, Size viewport) onSettled;

    /// Is told which part of the content somebody wants to see, and sets the offset that
    /// shows it.
    void delegate(Rect region) onScrollTo;

protected:
    override Size measureOverride(Size availableSize)
    {
        _offered = availableSize;
        _extent = Size(0, 0);

        // Infinite is the way to ask how large something would like to be.
        immutable room = Size(_growsAcross ? float.infinity : availableSize.width,
                              _growsDown ? float.infinity : availableSize.height);

        foreach (child; visualChildren)
        {
            child.measure(room);
            _extent = child.desiredSize;
        }

        return Size(smaller(_extent.width, availableSize.width),
                    smaller(_extent.height, availableSize.height));
    }

    override Size arrangeOverride(Size finalSize)
    {
        if (onSettled !is null)
            onSettled(_extent, finalSize);

        // At a whole pixel, or every text in it would be blurred while it is scrolled
        // by parts of one.
        _placed = whole(_offset);

        immutable place = Rect(-_placed.x, -_placed.y,
                               _growsAcross ? larger(_extent.width, finalSize.width) : finalSize.width,
                               _growsDown ? larger(_extent.height, finalSize.height) : finalSize.height);

        foreach (child; visualChildren)
            child.arrange(place);

        return finalSize;
    }

    override Rect scrollTo(Rect region)
    {
        if (onScrollTo is null)
            return region;

        // The place in the content, which is still where the last layout has put it,
        // whatever the offset has become since.
        region.x += _placed.x;
        region.y += _placed.y;

        onScrollTo(region);

        // And what will be seen of it here, which is all that what is around this can
        // show.
        immutable there = whole(_offset);
        immutable left = within(region.x - there.x, actualWidth);
        immutable top = within(region.y - there.y, actualHeight);

        return Rect(left, top,
                    within(region.x + region.width - there.x, actualWidth) - left,
                    within(region.y + region.height - there.y, actualHeight) - top);
    }

private:
    static Point whole(Point place)
    {
        import std.math.rounding : round;

        return Point(round(place.x), round(place.y));
    }

    static float within(float where, float last) pure nothrow @nogc
    {
        return larger(0, smaller(where, last));
    }

    static float smaller(float a, float b) pure nothrow @nogc { return a < b ? a : b; }
    static float larger(float a, float b) pure nothrow @nogc { return a > b ? a : b; }

    bool  _growsAcross;
    bool  _growsDown;
    Size  _extent = Size(0, 0);
    Size  _offered = Size(0, 0);
    Point _offset;
    Point _placed = Point(0, 0);
}
