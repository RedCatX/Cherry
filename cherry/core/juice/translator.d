module cherry.core.juice.translator;

/*
 * Markup into D, at compile time.
 *
 * A juice file is read with `import`, parsed, and turned into statements that a
 * string mixin drops into the method that asked for them.  Nothing is loaded at
 * startup and nothing can fail there: a window described in markup is a window
 * built by ordinary D.
 *
 * So every complaint this can raise is a compiler complaint, and the `#line`
 * directives it emits are what make one point into the juice file rather than
 * into the generated text.
 *
 * What it writes calls into convert.d -- juiceLiteral for a value,
 * setJuiceProperty for an attached one -- and it does not import that module,
 * because it never calls them: it spells their names.  See the package module
 * for why that still works where the mixin lands.
 */

import std.conv : text;

import cherry.core.juice.syntax;
import cherry.core.juice.parser;

/**
 * The D source that builds the components described by a juice file.
 *
 * Used as `mixin(LoadComponents!("mainwin.juice"));` -- a string mixin, not a
 * template mixin.  What a juice file describes is assignments and statements,
 * and a template mixin may only introduce declarations, so `mixin Load...!()`
 * would report a basic type expected where the first property name stands.
 * The file is read with `import`, so its directory must be on -J.
 */
template LoadComponents(string fileName)
{
    enum LoadComponents = juiceToD(import(fileName), fileName);
}

string juiceToD(string juice, string fileName)
{
    auto p = createParser(juice, 1, fileName);
    assert(p.event == ParserEvent.ready, "Failed to parse " ~ fileName); 
    p.next;
    return translateJuice(p, true);
}

/*
 * A string as a D string literal: quoted, with everything that needs escaping
 * escaped.
 *
 * What the translator needs it for is the one remove it cannot avoid: a value
 * reaches juiceLiteral as a template argument that is itself a string, so the
 * D expression for that value -- which for a string from the markup is already
 * a quoted literal -- has to be spelled as the text of one.
 */
private string dStringLiteral(string value) pure
{
    static immutable hex = "0123456789abcdef";

    string result = `"`;

    foreach (ch; value)
    {
        switch (ch)
        {
            case '"':  result ~= `\"`;  break;
            case '\\': result ~= `\\`;  break;
            case '\n': result ~= `\n`;  break;
            case '\r': result ~= `\r`;  break;
            case '\t': result ~= `\t`;  break;

            default:
                // Bytes below space are the only ones a literal cannot carry;
                // everything else, multi-byte UTF-8 included, rides through.
                if (ch < 0x20)
                    result ~= `\x` ~ hex[ch >> 4] ~ hex[ch & 0xF];
                else
                    result ~= ch;
        }
    }

    return result ~ `"`;
}

unittest
{
    assert(dStringLiteral("Cherry") == `"Cherry"`);
    assert(dStringLiteral(`say "hi"`) == `"say \"hi\""`);
    assert(dStringLiteral("a\\b") == `"a\\b"`);
    assert(dStringLiteral("line\nbreak") == `"line\nbreak"`);
    assert(dStringLiteral("bell\x07") == `"bell\x07"`);
    assert(dStringLiteral("вишня") == "\"вишня\"", "UTF-8 rides through untouched");

    // What the translator actually asks of it: a lexeme that is already a
    // quoted literal, spelled as the text of one.
    assert(dStringLiteral(`"Cherry"`) == `"\"Cherry\""`);
    assert(dStringLiteral(`"say \"hi\""`) == `"\"say \\\"hi\\\"\""`);
}

string translateJuice(ref Parser!string p, bool inRootObject = false)
{
    string result;

    // What an attached property is written on.  The root object has no name of
    // its own -- the generated code is mixed into one of its own methods -- so
    // there it is `this`; a nested object is named, and naming it is clearer
    // than relying on the `with` it is wrapped in.
    string receiver = "this";

    void writeLine(string text, uint line)
    {
        import std.conv : to;

        result ~= `#line ` ~ to!string(line) ~ ` "` ~ p.file ~ `"` ~ "\r\n"
			   ~ text ~ "\r\n";
    }

    while (p.event != ParserEvent.end)
    {
        switch (p.event)
        {
            case ParserEvent.startObject:
                if (!inRootObject)
				{
                    writeLine(p.objectName ~ " = new " ~ p.objectType ~ "();", p.line);
					writeLine("with (" ~ p.objectName ~ ") {", p.line);
                    receiver = p.objectName;
				}
                p.next();
                break;

            case ParserEvent.property:
                {
                    string propertyName = p.property;
                    uint line = p.line;

                    // A dot makes it an attached property: everything before
                    // the last one is the type that registered it, the rest is
                    // the name it registered.  Nothing else in the grammar puts
                    // a dot in a property name.
                    size_t dot = propertyName.length;

                    foreach (i; 0 .. propertyName.length)
                        if (propertyName[i] == '.')
                            dot = i;

                    immutable attached = dot < propertyName.length;
                    immutable owner    = attached ? propertyName[0 .. dot] : null;
                    immutable member   = attached ? propertyName[dot + 1 .. $] : propertyName;

                    // The call an attached property is written through; see
                    // setJuiceProperty for why it goes to setValue rather than
                    // to the owner's own helpers.
                    string attachedCall(string valueExpr)
                    {
                        return "setJuiceProperty(" ~ receiver ~ ", getRtti!(" ~ owner
                             ~ ")(), " ~ dStringLiteral(member) ~ ", " ~ valueExpr ~ ", "
                             ~ dStringLiteral(p.file) ~ ", " ~ text(line) ~ ");";
                    }

                    p.next();
                    if (p.event == ParserEvent.value)
					{
                        if (p.value.type == ValueToken.Type.integerLiteral ||
                            p.value.type == ValueToken.Type.floatLiteral ||
                            p.value.type == ValueToken.Type.stringLiteral)
                        {
                            // The lexeme, exactly as the markup wrote it: a
                            // number with its base, a string with its quotes
                            // and its escapes.
                            //
                            // Every spelling this lexer takes is also a D
                            // spelling meaning the same thing -- the three
                            // string forms are D's three, the escape switch
                            // refuses anything outside D's set, and the four
                            // named entities are declared with D's own entity
                            // syntax and so cannot leave it.  So the source
                            // text is already the D that means it, and
                            // decoding it here only to spell it again would be
                            // the same work twice with one more place to get
                            // it wrong.  Whatever the escapes mean, they are
                            // read once, by the compiler.
                            immutable expr = p.value.text;

                            if (attached)
                            {
                                // No converter on this path: there is no
                                // property expression to take a typeof, so the
                                // value arrives as the type it is written as
                                // and is fitted to the property's own numeric
                                // type inside the call.
                                writeLine(attachedCall(expr), line);
                            }
                            else
                            {
                                // Through the converter, wrapped once more into
                                // the string literal the template parameter is.
                                // It is identity for anything that already
                                // fits, so a plain `width: 800` costs nothing;
                                // see juiceLiteral for what the rest buys.
                                writeLine(propertyName ~ " = juiceLiteral!(typeof("
                                          ~ propertyName ~ "), " ~ dStringLiteral(expr) ~ ");",
                                          line);
                            }
                        }
                        else if (p.value.type == ValueToken.Type.identifier ||
                                 p.value.type == ValueToken.Type._true ||
                                 p.value.type == ValueToken.Type._false ||
                                 p.value.type == ValueToken.Type._null)
                        {
                            // Verbatim: an identifier is already a D
                            // expression naming what it means, and true, false
                            // and null are their own conversions.
                            if (attached)
                                writeLine(attachedCall(p.value.text), line);
                            else
                                writeLine(propertyName ~ " = " ~ p.value.text ~ ";", line);
                        }
                        else
						{
                            //binding,
							//doubleBinding,
							//expressionBinding,
							//expression
                            assert(false, "Not implemented yet");
						}

                        p.next();
					}
                    else if (p.event == ParserEvent.startObject)
					{
                        string objectName = p.objectName;
                        result ~= translateJuice(p);

                        if (attached)
                            writeLine(attachedCall(objectName), line);
                        else
                            writeLine(propertyName ~ " = " ~ objectName ~ ";", line);
					}
				}
                break;

            case ParserEvent.endObject:
                // The nested call owns exactly one object, so it hands the
                // parser back on its closing brace; only the root keeps going.
                p.next();
                if (!inRootObject)
                {
                    writeLine("}", p.line);
                    return result;
                }
                break;

            default:
                assert(false, "Not implemented yet");
                break;
        }
    }

    return result;
}

unittest
{
    import std.algorithm.searching : canFind;

    // What the translator writes for each kind of value.  Literals go through
    // the converter carrying their lexeme untouched; identifiers and the three
    // keywords stay verbatim, because they already are the D that means them.
    enum code = juiceToD("{\n    title: \"Cherry\",\n    width: 800,\n"
                       ~ "    scale: 1.5,\n    lean: Lean.right,\n"
                       ~ "    raised: true,\n    brush: null\n}", "t.juice");

    static assert(code.canFind(`title = juiceLiteral!(typeof(title), "\"Cherry\"");`));
    static assert(code.canFind(`width = juiceLiteral!(typeof(width), "800");`));
    static assert(code.canFind(`scale = juiceLiteral!(typeof(scale), "1.5");`));
    static assert(code.canFind("lean = Lean.right;"));
    static assert(code.canFind("raised = true;"));
    static assert(code.canFind("brush = null;"));
    static assert(code.canFind(`#line 2 "t.juice"`),
                  "so a refused conversion points into the markup");
}

unittest
{
    import std.algorithm.searching : canFind;

    // A dotted name is written through the registry, on `this` at the root.
    enum atRoot = juiceToD(`{ Grid.row: 1, Grid.columnSpan: 2 }`, "t.juice");

    static assert(atRoot.canFind(
        `setJuiceProperty(this, getRtti!(Grid)(), "row", 1, "t.juice", 1);`));
    static assert(atRoot.canFind(
        `setJuiceProperty(this, getRtti!(Grid)(), "columnSpan", 2, "t.juice", 1);`));

    // And on the object's own name inside a nested one, where `this` would be
    // the enclosing method's.
    enum nested = juiceToD("{\n  content: Panel => inner {\n    Grid.row: 3\n  }\n}", "t.juice");

    static assert(nested.canFind(
        `setJuiceProperty(inner, getRtti!(Grid)(), "row", 3, "t.juice", 3);`));
    static assert(nested.canFind("content = inner;"), "and the object itself still lands");

    // A plain name is untouched by any of this.
    static assert(juiceToD(`{ width: 800 }`, "t.juice")
        .canFind(`width = juiceLiteral!(typeof(width), "800");`));
}

unittest
{
    // A string means the same thing after the trip through generated code that
    // it meant in the markup, in each of the spellings the lexer takes.
    //
    // The lexeme travels verbatim, so what reads the escapes is the D
    // compiler; these are the cases that would catch it if some spelling the
    // markup allows ever stopped being D that means the same.
    //
    // The import is what the package module does for everybody else: code
    // generated here names juiceLiteral, and the name has to be in scope
    // wherever the mixin lands -- which for this test is right here.
    import cherry.core.juice.convert : juiceLiteral;

    static class Bucket
    {
        string title;
    }

    auto escaped = new Bucket;
    with (escaped) { mixin(juiceToD(`{ title: "a\nb" }`, "t.juice")); }
    assert(escaped.title == "a\nb", "an escape decoded once, not twice and not never");
    assert(escaped.title.length == 3);

    auto wysiwyg = new Bucket;
    with (wysiwyg) { mixin(juiceToD("{ title: `a\\nb` }", "t.juice")); }
    assert(wysiwyg.title == `a\nb`, "and a wysiwyg string keeps its backslash");
    assert(wysiwyg.title.length == 4);

    // A quote inside a string survives being written back out as a literal
    // inside a literal -- the two removes the escaper is applied across.
    auto quoted = new Bucket;
    with (quoted) { mixin(juiceToD(`{ title: "say \"hi\"" }`, "t.juice")); }
    assert(quoted.title == `say "hi"`);

    auto unicode = new Bucket;
    with (unicode) { mixin(juiceToD(`{ title: "вишня" }`, "t.juice")); }
    assert(unicode.title == "вишня");
}
