module cherry.ui.controls.rangebase;

/*
 * A module constructor here is safe for the reason stackpanel.d's banner spells
 * out: the imports of this package run one way.
 */

import cherry.core.property;
import cherry.core.rtti;
import cherry.core.value;
import cherry.ui.controls.control;

/**
 * A control with a number that lies between two others: a scroll bar, a slider, a
 * progress bar.
 *
 * **The value is always within the range**, whichever of the three has changed, and
 * the maximum is never below the minimum.  What was assigned is not forgotten,
 * though: a value that did not fit takes effect once the range has room for it.  So
 * the three can be assigned, or follow a binding, in any order.
 */
abstract class RangeBase : Control
{
    shared static this()
    {
        PropertyMetadata minimumMeta;
        minimumMeta.defaultValue = Value(0.0f);
        minimumMeta.onPropertyChanged ~= &minimumChanged;

        minimumProperty = Property.register("minimum",
            getRtti!float(), getRtti!RangeBase(), minimumMeta, &isFiniteNumber);

        PropertyMetadata maximumMeta;
        maximumMeta.defaultValue = Value(100.0f);
        maximumMeta.onCoerceValue = &notBelowMinimum;
        maximumMeta.onPropertyChanged ~= &maximumChanged;

        maximumProperty = Property.register("maximum",
            getRtti!float(), getRtti!RangeBase(), maximumMeta, &isFiniteNumber);

        PropertyMetadata valueMeta;
        valueMeta.defaultValue = Value(0.0f);
        valueMeta.onCoerceValue = &withinRange;

        valueProperty = Property.register("value",
            getRtti!float(), getRtti!RangeBase(), valueMeta, &isFiniteNumber);
    }

    static immutable(Property) minimumProperty;
    static immutable(Property) maximumProperty;
    static immutable(Property) valueProperty;

    /// The least the value can be: 0, unless something else is said.
    @property float minimum() const
    {
        return getValue(minimumProperty).get!float;
    }

    /// ditto
    @property void minimum(float value)
    {
        setValue(minimumProperty, Value(value));
    }

    /// The most the value can be: 100, unless something else is said.
    @property float maximum() const
    {
        return getValue(maximumProperty).get!float;
    }

    /// ditto
    @property void maximum(float value)
    {
        setValue(maximumProperty, Value(value));
    }

    /// The number between the two.
    @property float value() const
    {
        return getValue(valueProperty).get!float;
    }

    /// ditto
    @property void value(float value)
    {
        setValue(valueProperty, Value(value));
    }

private:
    static void minimumChanged(const(Object) obj, const(Value), const(Value))
    {
        if (auto range = cast(RangeBase) cast() obj)
        {
            range.coerceValue(maximumProperty);
            range.coerceValue(valueProperty);
        }
    }

    static void maximumChanged(const(Object) obj, const(Value), const(Value))
    {
        if (auto range = cast(RangeBase) cast() obj)
            range.coerceValue(valueProperty);
    }

    static Value notBelowMinimum(Object obj, Value value)
    {
        immutable minimum = (cast(RangeBase) obj).minimum;
        return value.get!float < minimum ? Value(minimum) : value;
    }

    static Value withinRange(Object obj, Value value)
    {
        auto range = cast(RangeBase) obj;
        immutable number = value.get!float;

        return number > range.maximum ? Value(range.maximum)
             : number < range.minimum ? Value(range.minimum) : value;
    }
}

package:

bool isFiniteNumber(const(Value) value)
{
    immutable number = value.get!float;
    return number > -float.infinity && number < float.infinity;
}

version (unittest)
{
    private static class Plain : RangeBase
    {
    }
}

unittest
{
    // In whatever order they come, they end up the same.
    import std.algorithm.sorting : nextPermutation;

    int[] order = [0, 1, 2];

    do
    {
        auto range = new Plain;

        foreach (which; order)
            final switch (which)
            {
                case 0: range.minimum = 200; break;
                case 1: range.maximum = 500; break;
                case 2: range.value = 450; break;
            }

        assert(range.minimum == 200 && range.maximum == 500 && range.value == 450);
    }
    while (nextPermutation(order));
}

unittest
{
    // Never outside, whatever is done to it, and never forgotten.
    import std.exception : assertThrown;

    auto range = new Plain;
    assert(range.minimum == 0 && range.maximum == 100 && range.value == 0);

    range.value = 70;
    range.maximum = 50;
    assert(range.value == 50);
    range.maximum = 60;
    assert(range.value == 60);
    range.maximum = 100;
    assert(range.value == 70);

    // What fits a window needs no scrolling, and the room left over is negative.
    range.maximum = -30;
    assert(range.maximum == 0 && range.value == 0);
    range.minimum = -50;
    assert(range.maximum == -30 && range.value == -30);

    range.minimum = 0;
    range.maximum = 100;
    range.value = -5;
    assert(range.value == 0);

    foreach (wrong; [float.nan, float.infinity, -float.infinity])
    {
        assertThrown(range.value = wrong);
        assertThrown(range.minimum = wrong);
        assertThrown(range.maximum = wrong);
    }
}

unittest
{
    // By the time anybody hears of a change, all three fit together again.
    import cherry.core.obj : CherryObject;

    auto range = new Plain;
    range.value = 80;

    float[] values;
    range.onPropertyChanged ~= (CherryObject, immutable(Property) property, const(Value), const(Value) now) {
        assert(range.minimum <= range.value && range.value <= range.maximum);
        if (property is RangeBase.valueProperty)
            values ~= now.get!float;
    };

    range.maximum = 40;
    range.minimum = 60;
    range.maximum = 100;
    range.minimum = 0;
    assert(values == [40, 60, 80]);
}
