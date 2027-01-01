module cherry.core.juice;

/**
 * JUICE: the markup a Cherry interface can be described in.
 *
 * **It becomes D at compile time**, and that one fact settles most of what
 * follows.  A file is read with `import`, parsed, and turned into statements
 * that a string mixin drops into the method that asked for them -- so a window
 * described in markup is a window built by ordinary D, with nothing left to
 * load and nothing to fail at startup.
 *
 * The package is four modules, and they run one way:
 *
 * $(UL
 *   $(LI `syntax` -- what a document is made of: values, operators, events,
 *        the error.  Knows nothing about reading one.)
 *   $(LI `parser` -- the lexer and the event parser, one type, reading text and
 *        reporting what it found.  Knows nothing about D.)
 *   $(LI `compiler` -- markup into D source, with `#line` pointing back into
 *        the juice file, and LoadComponents to mix the result in.)
 *   $(LI `convert` -- what the generated code calls: a markup value as a value
 *        of the framework.  The only one that knows the framework exists.)
 * )
 *
 * **Import the package, not its modules.** The code the compiler produces is
 * mixed into the caller's own module, and it names `juiceLiteral` and
 * `setJuiceProperty` from `convert`; those have to be in scope *there*, not
 * where the translation ran.  A selective import of one module leaves generated
 * code that will not compile, and the error names a template rather than the
 * import that was too narrow.
 *
 * **Values are converted by the type they land on.** A property is assigned in
 * the generated code, so its type is right there for the compiler to name, and
 * `juiceLiteral` turns the lexeme into a value of it: a string reaches the
 * type's own `static T fromJuice(string)`, an enum reaches its member, a number
 * reaches a declared constructor, and anything that already fits passes
 * through.  This is where WPF puts TypeConverter, and the difference is when it
 * runs: a malformed thickness or colour is a build error pointing at the line
 * of the juice file that wrote it, not an exception when the window opens.  The
 * exception is a converter that has to build a class -- brushes bind to a
 * dispatcher and cannot be made at compile time, so those report when the
 * generated code runs.
 *
 * **An element needs no property.** Written right among the properties of
 * another one, it goes to the default property of that one's class, which the
 * class names with `@juiceContent`:
 * ---
 * Window {
 *     title: "Sure?",
 *     StackPanel {
 *         spacing: 5,
 *         Button { content: "Yes" }
 *         Button { content: "No" }
 *     }
 * }
 * ---
 * This is `content: StackPanel { children: [ ... ] }` said shorter, and either
 * way stays open -- but not both for one property of one object.  What tells an
 * element from a property is the token after the name, a brace against a colon.
 * So the class has to be there: `{ ... }` alone takes its class from a property
 * or an array, and stands only after `property:` or between square brackets.
 *
 * Members are separated by commas.  After a closing brace the comma may be left
 * out; after any other value, and in an array, it may not.
 *
 * **A name for a value is what it stands for.** `style: quiet` gives the property
 * what `quiet` is in the class the markup lands in, once, when the generated code
 * gets there; so an object is named after it has been written, not before.  With
 * `@` in front it is a binding: the property follows the source from then on.
 *
 * **`Style`, `Template` and `State` describe other objects** instead of being
 * configured themselves, and that is why the compiler knows these three words:
 * ---
 * Style => quiet {
 *     target: Button,
 *     background: "#eeeeee",
 *     padding: "11,5,11,6",
 *     template: Template {
 *         Border => border {
 *             background: @background,
 *             ContentPresenter { margin: @padding }
 *         }
 *         State { when: @isMouseOver, border.background: "#ddeeff" }
 *         State { when: @{ !isEnabled }, border.opacity: 0.5 }
 *     }
 *     State { when: @isDefault, borderThickness: 2 }
 * }
 * ---
 * Inside of them the names in a binding are those of the control: `@padding` is
 * the padding of whichever button gets the style.  In a template they can also
 * begin with the name of a part, `@border.background`, wherever the part is
 * written.
 *
 * $(UL
 *   $(LI `target` is the class it is for.  It may be left out for the `style` or
 *        the `template` of an object, and in these places the word `Style` or
 *        `Template` may be, too.  `basedOn` names the style it goes on from.)
 *   $(LI The properties of a style are those of the control, checked by name and
 *        type like any others.  A template has none, only one part with all the
 *        others in it.)
 *   $(LI An element in a template becomes a part, made anew for each control and
 *        found by its name.  Anything else -- a brush, a pen -- is a value, made
 *        once for all of them; nothing in it can be bound.)
 *   $(LI A `State` says when it is on, and what is different then: in a style for
 *        the control itself, in a template for its parts, `part.property`.  Of
 *        two that are on the later one wins.)
 * )
 *
 * What comes out is what a program would write by hand, with StyleFor and
 * TemplateFor.  The compiler knows the words and nothing about the classes: they
 * tell by a few members what they take, see `convert`.
 *
 * **A member whose name is a keyword of D** has an underscore after it there and
 * none in markup: `template` is `template_`.
 *
 * **A dotted name is an attached property**, and it is written through the
 * property registry into `setValue` -- `Grid.row: 1` finds what Grid registered
 * under `row` and sets it.  Not through Grid's own `setRow`: that helper is a
 * wrapper over the same call, and reaching for it would teach the compiler a
 * naming convention for methods when the mechanism underneath takes a property
 * and a value.  Nothing in this package knows any control exists.
 *
 * Both of those rest on one rule kept elsewhere: **a property is registered
 * under exactly the name of its accessor**.  That is what lets the markup name
 * be the D name for an ordinary property, and the registry key for an attached
 * one; see Property.name.
 *
 * **In a palette a dotted name is a colour that a class has declared**, and it is
 * read by the same name:
 * ---
 * palette: { accent: "#0067c0", Rating.star: "#ffaa00" }
 * ...
 * background: @palette.Rating.star
 * ---
 * In D this is `palette.of!Rating.star`, so both are checked by the build.  It works
 * for any object that keeps something for other classes, see `juiceKeeps`.
 */

public import cherry.core.juice.syntax;
public import cherry.core.juice.parser;
public import cherry.core.juice.convert;
public import cherry.core.juice.compiler;
