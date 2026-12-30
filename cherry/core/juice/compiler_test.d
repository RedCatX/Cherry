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
 * even std.conv.  Everything the generated code needs, it imports itself.  The
 * one name taken from convert.d is the attribute a class declares its default
 * property with, which is no concern of the generated code's.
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

version (unittest)
{
    import cherry.core.juice.convert : juiceContent;

    /// Takes any number of elements, in an array it is assigned.
    @juiceContent("leaves")
    private class Bush : Leaf
    {
        string title;
        Leaf[] leaves;
        Pot    pot;
        Bush   under;
        Bush[] beside;
    }

    /// Takes a single one.
    @juiceContent("leaf")
    private class Pot : Leaf
    {
        Leaf leaf;
    }

    /// Takes any number, into a container that is there already.
    @juiceContent("basket")
    private class Pantry : Shelf { }
}

unittest
{
    // Elements without a property go to the default one, which here is
    // inherited: among the properties, in the order they are written.
    static class Hedge : Bush
    {
        Twig twig;

        this()
        {
            mixin(JuiceCompiler.loadFromText(
                `Hedge {
                     Leaf { n: 1 }
                     title: "green",
                     Twig => twig { n: 2 }
                     Bush { Leaf { n: 4 } Leaf { n: 5 } n: 3 },
                     n: 6
                 }`,
                "t.juice", __LINE__));
        }
    }

    auto hedge = new Hedge;

    assert(hedge.title == "green" && hedge.n == 6);
    assert(hedge.leaves.length == 3);
    assert(hedge.leaves[0].n == 1);
    assert(hedge.leaves[1] is hedge.twig && hedge.twig.n == 2);

    auto inner = cast(Bush) hedge.leaves[2];

    assert(inner.n == 3 && inner.leaves.length == 2);
    assert(inner.leaves[0].n == 4 && inner.leaves[1].n == 5);
}

unittest
{
    // The type of the property says what becomes of them: one is assigned,
    // and a container that cannot be replaced is filled.
    static class Potted : Pot
    {
        this()
        {
            mixin(JuiceCompiler.loadFromText(`Potted { Twig { n: 1 } }`, "t.juice", __LINE__));
        }
    }

    static class Stored : Pantry
    {
        this()
        {
            mixin(JuiceCompiler.loadFromText(
                `Stored { Leaf { n: 1 } Twig { n: 2 } }`, "t.juice", __LINE__));
        }
    }

    auto potted = new Potted;
    assert(cast(Twig) potted.leaf !is null && potted.leaf.n == 1);

    auto stored = new Stored;
    auto basket = stored.basket;
    assert(basket.items.length == 2 && basket[1].n == 2);
}

unittest
{
    // An object that leaves its class out has a default property all the same:
    // that of the class it turns out to be.
    static class Garden : Bush
    {
        this()
        {
            mixin(JuiceCompiler.loadFromText(
                `Garden {
                     pot: { Leaf { n: 1 } }
                     under: { Leaf { n: 2 } pot: { Leaf { n: 3 } } Leaf { n: 4 } }
                     beside: [ { Leaf { n: 5 } }, { n: 6 } ],
                     Leaf { n: 7 }
                 }`,
                "t.juice", __LINE__));
        }
    }

    auto garden = new Garden;

    assert(garden.pot.leaf.n == 1);
    assert(garden.under.leaves.length == 2);
    assert(garden.under.leaves[0].n == 2 && garden.under.leaves[1].n == 4);
    assert(garden.under.pot.leaf.n == 3);
    assert(garden.beside.length == 2 && garden.beside[0].leaves[0].n == 5);
    assert(garden.leaves.length == 1 && garden.leaves[0].n == 7);
}

unittest
{
    // What stops the build, each beside the nearest thing that does not.
    static class Trial(string markup) : Bush
    {
        void build()()
        {
            mixin(JuiceCompiler.loadFromText(markup, "t.juice", __LINE__));
        }
    }

    enum builds(string markup) = __traits(compiles, (new Trial!markup).build());

    // One element where there is room for one.
    static assert( builds!`{ Pot { Leaf {} } }`);
    static assert(!builds!`{ Pot { Leaf {} Leaf {} } }`);

    // A class that says nothing of a default property.
    static assert( builds!`{ Leaf { n: 1 } }`);
    static assert(!builds!`{ Leaf { Leaf {} } }`);

    // The same property by name as well, before the element or after it.
    static assert( builds!`{ leaves: [ Leaf {} ] }`);
    static assert(!builds!`{ leaves: [ Leaf {} ], Leaf {} }`);
    static assert(!builds!`{ Leaf {} leaves: [ Leaf {} ] }`);
    static assert(!builds!`{ Pot { leaf: Leaf {} Leaf {} } }`);

    // An element the property cannot hold.
    static assert( builds!`{ beside: [ Bush {} ] }`);
    static assert(!builds!`{ Board {} }`);

    // A colon left out, and a class left out.
    static assert( builds!`{ pot: { n: 1 } }`);
    static assert(!builds!`{ pot { n: 1 } }`);
    static assert(!builds!`{ { n: 1 } }`);
}

unittest
{
    // An empty array leaves nothing of what was there, whether the property
    // is assigned or its container filled.
    static class Bare : Board
    {
        int[][] rows;

        this()
        {
            leaves = [new Leaf];

            mixin(JuiceCompiler.loadFromText(
                `Bare { leaves: [], rows: [ [], [ 1, 2 ] ] }`, "t.juice", __LINE__));
        }
    }

    static class SoldOut : Shelf
    {
        this()
        {
            basket.items = [new Leaf];

            mixin(JuiceCompiler.loadFromText(`SoldOut { basket: [] }`, "t.juice", __LINE__));
        }
    }

    auto bare = new Bare;

    assert(bare.leaves.length == 0);
    assert(bare.rows == [[], [1, 2]]);
    assert((new SoldOut).basket.items.length == 0);
}

unittest
{
    // The names the compiler makes up are its own business: a message says
    // which class it is about.  Quoted, such a name could only be on its way
    // into a message.
    import std.algorithm.searching : canFind;

    foreach (markup; [`{ m: 1 }`, `{ leaf: Leaf { m: 1 } }`, `{ leaf: { m: 1 } }`,
                      `{ width: @source }`, `{ leaf: Leaf { n: @source } }`])
    {
        immutable code = JuiceCompiler.loadFromText(markup, "t.juice");

        assert(!code.canFind(`"this"`) && !code.canFind(`"__obj`), code);
    }
}

unittest
{
    // A name for a value is what it stands for where the markup is: a field, a
    // constant, an object from further up, with or without something around it.
    static class Named : Board
    {
        enum narrow = 40;

        Board model;
        Twig  twig;
        Leaf  last;

        this()
        {
            model = new Board;
            model.title = "given";

            mixin(JuiceCompiler.loadFromText(
                `Named {
                     leaf: Twig => twig { n: narrow },
                     title: model.title,
                     width: narrow * 2 + twig.n,
                     leaves: [ twig, Leaf => last { n: 1 }, last ]
                 }`,
                "t.juice", __LINE__));
        }
    }

    auto named = new Named;

    assert(named.title == "given" && named.width == 120 && named.twig.n == 40);
    assert(named.leaves.length == 3 && named.leaves[0] is named.twig && named.leaves[2] is named.last);

    // It is read when it is written, so it has to be there by then.
    static class Early : Board
    {
        Leaf late;

        this()
        {
            mixin(JuiceCompiler.loadFromText(
                `Early {
                     leaf: late,
                     leaves: [ Leaf => late { n: 1 } ]
                 }`, "t.juice", 7));
        }
    }

    import std.exception : collectExceptionMsg;
    assert(collectExceptionMsg(new Early) == "t.juice(8): Juice Error: `late` is not there yet;"
                                             ~ " what a name stands for is made before it is used");
}

unittest
{
    // What the parser refuses is said like everything else that is wrong: by the
    // build, with the line of the markup.
    import std.algorithm.searching : canFind, startsWith;

    immutable code = JuiceCompiler.loadFromText("Board {\n title: \"a\"\n width: 1 }", "t.juice");
    assert(code.startsWith("static assert(false, ") && code.canFind("t.juice(3)"), code);
}

unittest
{
    // A number keeps its sign, by itself, in an array and where it is converted.
    static class Below : Board
    {
        this()
        {
            mixin(JuiceCompiler.loadFromText(
                `Below { width: -3, leaves: [ Leaf { n: -4 }, Leaf { n: +5 } ] }`, "t.juice", __LINE__));
        }
    }

    auto below = new Below;
    assert(below.width == -3 && below.leaves[0].n == -4 && below.leaves[1].n == 5);
}
