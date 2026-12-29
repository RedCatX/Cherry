module cherry.core.juice.compiler_test;

/*
 * The compiler exercised the way it is used: markup compiled into a class and
 * the class then built.
 *
 * **A module of its own, and not by taste.** These tests run the compiler at
 * compile time, and a compile-time call into a module that is itself still
 * being analysed reaches paths the compiler has not finished with -- DMD says
 * "cannot interpret ... at compile time" and names an ordinary array append.
 * From here the same markup compiles, because compiler.d is done by then.
 * cherry/core/obj_test.d exists for the same kind of reason.
 *
 * It also proves something no test inside the package can: **this module
 * imports the compiler and nothing else.** Not convert.d, which holds
 * juiceLiteral and juiceValue; not cherry.core.rtti, which holds getRtti; not
 * even std.conv.  Everything the generated code needs, it imports itself.
 */

import cherry.core.juice.compiler;

version (unittest)
{
   /*
    * A target with one property of each shape the compiler has a path for,
    * and a derived class to put into a base-typed array.
    */
    private class Leaf { int n; }
    private class Twig : Leaf { }

    private class Board
    {
        string title;
        int    width;
        Leaf   leaf;
        Leaf[] leaves;
    }
}

unittest
{
    // Two properties in one object -- the second is the one that catches a
    // property left behind on the stack.
    static class Filled : Board
    {
        this()
        {
            mixin(JuiceCompiler.loadFromText(
                `Filled { title: "App", width: 800 }`, "t.juice", __LINE__));
        }
    }

    auto filled = new Filled;

    assert(filled.title == "App");
    assert(filled.width == 800);
}

unittest
{
    // An object and an array as property values: the value channel, which is
    // the only one that could carry either -- neither has a spelling in the
    // markup for juiceLiteral to restore.
    static class Grown : Board
    {
        this()
        {
            mixin(JuiceCompiler.loadFromText(
                `Grown { leaf: Leaf {}, leaves: [ Leaf {}, Twig {} ] }`,
                "t.juice", __LINE__));
        }
    }

    auto grown = new Grown;

    assert(grown.leaf !is null);
    assert(grown.leaves.length == 2);
    assert(cast(Twig) grown.leaves[1] !is null,
           "a derived element lands in the base array the property declares");
}

unittest
{
    // Two juice files in one constructor.  Each mixin is a block of its own,
    // so the names the compiler invents -- the file name among them -- belong
    // to one of them and do not collide.
    static class Twice : Board
    {
        this()
        {
            mixin(JuiceCompiler.loadFromText(`Twice { title: "one" }`, "a.juice", __LINE__));
            mixin(JuiceCompiler.loadFromText(`Twice { width: 5 }`, "b.juice", __LINE__));
        }
    }

    auto twice = new Twice;

    assert(twice.title == "one" && twice.width == 5);
}

version (unittest)
{
    /// Holds others of its kind, so that an array can stand inside an array.
    private class Branch : Leaf
    {
        Leaf[] leaves;
    }

   /*
    * A container the object keeps for itself: read-only as a property, and
    * filled by the assignment it declares.
    */
    private class Basket
    {
        Leaf[] items;

        Leaf opIndex(size_t i) { return items[i]; }
        Leaf[] opIndex() { return items; }
        void opAssign(Leaf[] value) { items = value; }
    }

    private class Shelf
    {
        this() { _basket = new Basket; }

        @property Basket basket() { return _basket; }

        private Basket _basket;
    }
}

unittest
{
    // An array inside an array, and another after it: each closes under the
    // name it was opened with, not under the last one handed out.
    static class Nested : Board
    {
        this()
        {
            mixin(JuiceCompiler.loadFromText(
                `Nested { leaves: [ Branch { leaves: [ Leaf { n: 1 }, Leaf { n: 2 } ] },
                                    Branch { leaves: [ Leaf { n: 3 } ] },
                                    Leaf { n: 4 } ] }`,
                "t.juice", __LINE__));
        }
    }

    auto nested = new Nested;

    assert(nested.leaves.length == 3);

    auto first = cast(Branch) nested.leaves[0];
    auto second = cast(Branch) nested.leaves[1];

    assert(first.leaves.length == 2 && first.leaves[1].n == 2);
    assert(second.leaves.length == 1 && second.leaves[0].n == 3);
    assert(nested.leaves[2].n == 4);
}

unittest
{
    // An array for a container that cannot be replaced goes into it.
    static class Stocked : Shelf
    {
        this()
        {
            mixin(JuiceCompiler.loadFromText(
                `Stocked { basket: [ Leaf { n: 1 }, Twig { n: 2 } ] }`,
                "t.juice", __LINE__));
        }
    }

    auto stocked = new Stocked;

    assert(stocked.basket.items.length == 2);
    assert(stocked.basket[1].n == 2);
    assert(cast(Twig) stocked.basket[1] !is null);
}

unittest
{
    // Objects without a class take it from what the array is of, and each is
    // put in once -- among others that name theirs, and in either kind of
    // container.
    static class Unnamed : Board
    {
        this()
        {
            mixin(JuiceCompiler.loadFromText(
                `Unnamed { leaves: [ { n: 1 }, Twig { n: 2 }, { n: 3 } ] }`,
                "t.juice", __LINE__));
        }
    }

    static class Restocked : Shelf
    {
        this()
        {
            mixin(JuiceCompiler.loadFromText(
                `Restocked { basket: [ { n: 4 }, { n: 5 } ] }`, "t.juice", __LINE__));
        }
    }

    auto unnamed = new Unnamed;

    assert(unnamed.leaves.length == 3);
    assert(unnamed.leaves[0].n == 1 && unnamed.leaves[1].n == 2 && unnamed.leaves[2].n == 3);
    assert(typeid(unnamed.leaves[0]) is typeid(Leaf), "of the type the array declares");

    auto restocked = new Restocked;

    assert(restocked.basket.items.length == 2);
    assert(restocked.basket[0].n == 4 && restocked.basket[1].n == 5);
}

unittest
{
    // What is left over after the root object stops the build.
    static class Cut : Board
    {
        void whole()()
        {
            mixin(JuiceCompiler.loadFromText(
                `Cut { title: "App", width: 800 }`, "t.juice", __LINE__));
        }

        void cut()()
        {
            mixin(JuiceCompiler.loadFromText(
                `Cut { title: "App" }, width: 800 }`, "t.juice", __LINE__));
        }
    }

    auto cut = new Cut;

    static assert(__traits(compiles, cut.whole()));
    static assert(!__traits(compiles, cut.cut()));
}
