# Limitations

`Full Rails reload`? You waited for Rails to reload your app. You were doing that anyway.

`Patched` and you're still getting the old answer? [Try a full reload](#how-can-you-tell-whether-its-incrementally) without touching the file.

## It says `Patched`. Why does checkout still charge for shipping?

The cart calls `ShippingCalculator.free?` every time. Checkout saved a copy when the class loaded.

```ruby
FREE_SHIPPING = ShippingCalculator.method(:free?)
```

If checkout loaded through Rails' main autoloader under your app root, [Incrementally can catch this](INTERNALS.md#what-could-still-go-wrong). Change `free?` and you'll get a full reload. The log points to the line in checkout that saved the method.

What if the shipping rule tells checkout which method to call?

```ruby
FREE_SHIPPING = calculator.method(rule_name)
```

Now you can get `true` from `ShippingCalculator.free?(5_000)` and `false` from `FREE_SHIPPING.call(5_000)`. Same cart, same $50 worth of stuff. Checkout still has the old method.

Incrementally can't tell what was in `rule_name` when checkout loaded. A helper in another file or a cached result can give you the same problem.

Put `# incrementally: off` in **`shipping_calculator.rb`**. That's the file you're saving. Next time you edit it, Rails will reload checkout too, assuming checkout is reloadable.

Saved the method in an initializer? Restart your server. A full reload won't run it again.

## Why did the whole app reload for a one-line change?

```text
[Incrementally] Full Rails reload (unsupported edit) app/controllers/orders_controller.rb:2 — extend can change method lookup or retain an old method
```

You changed line 200. What's wrong with line 2?

That's where Incrementally gave up. It checks the whole file, before and after the edit. If the log says `previous version`, you may have just deleted the offending line.

| What's in the file | What that means for your edit |
|---|---|
| `include`, `extend`, `prepend`, aliases or a custom class method that registers something | A class can [include a module that just supplies instance methods](INTERNALS.md#what-about-concerns) if Incrementally can check its source and hooks. `extend ActiveSupport::Concern` works too. Other setup can keep a copy of a method. |
| A concern with an `included` or `prepended` block | Editing a concern with `included { before_save :calculate_tax }` can work. [Only a few callbacks with symbol names qualify.](INTERNALS.md#what-about-concerns) Changing the block or using `prepended` gets a full reload. |
| A model callback | [You can edit `calculate_tax` with either `before_save :calculate_tax` or `before_save { calculate_tax }`.](INTERNALS.md#what-about-active-record) Change the callback itself and Rails reloads the app. |
| An override of `table_name`, `table_name_prefix`, `table_name_suffix`, `inheritance_column` or `model_name` | Rails can keep using the old table, query or partial path. A method edit in that file gets a full reload. |
| A new `self.default_scope` or a new `serialize` or `serialize_cast_value` method on an attribute type | Rails may have already decided which scope or serializer to use. Adding the method gets a full reload. |
| A new public method on a module used by an attached Active Support subscriber | The subscriber needs another chance to register the event. |
| A controller callback | [`before_action :load_cart` can stay.](INTERNALS.md#what-about-controller-callbacks) A block or lambda gets a reload, as does changing which actions the callback runs on. |
| A class method that uses `@price` or any method that uses `@@price` | That value can outlive the edit. Rails reloads even if you changed a different method in the same file. |
| An array in a constant | `ZONES = [:us, :ca].freeze` can stay. Add `:mx` and Rails reloads the app. [What's inside the array matters too.](INTERNALS.md#when-does-rails-take-over) |
| A heredoc outside a method | You can edit the SQL inside a method. If the heredoc starts or ends outside the method, Rails reloads the app. |
| `class << self` | Ordinary methods and visibility declarations work. Open a different object or put other setup in the block and Rails takes over. |
| Multiple top-level classes | Rails reloads the app. |
| A method you removed, renamed or made private | Rails rebuilds the class. Adding a method or changing its arguments can work in place. |
| A change to a constant, superclass or class name, or a file you moved or deleted | Rails handles the change. A [new class in its own file](INTERNALS.md#how-about-a-whole-new-class) can work in an existing autoload directory. |
| An existing file Rails hasn't loaded yet | There's nothing to compare your edit with. Try loading the page that uses it before your next edit. |

Change a route and a controller action together and the routes reloader gets a vote too. One file that needs a full reload is enough. Rails reloads once.

## Why did the callback run again?

`to_prepare` runs once per successful patch. Your class unload callbacks haven't run at all. If one empties an array and the other appends to it, have a look at that array after a few saves.

If a callback raises, the next check asks Rails for a full reload. Anything the callback already did, including writes to the database, can stick around.

[Canvas LMS](benchmark/real-apps.md#what-happened-in-canvas-lms) got a 500 trying to register permissions on a frozen hash. If that work can wait until the next full reload, [leave that initializer's callbacks to Rails](README.md#what-if-a-to_prepare-block-needs-a-fresh-class).

## It worked on the second refresh

With the evented watcher you can beat the notification. Save two files and you can beat just the second one. [You can shorten the wait](README.md#how-often-does-it-check-for-changes), but the watcher has no idea you're about to save another file.

Polling checks each file's modification time, size and inode. An edit that leaves all three alone can slip by. You pay for those checks even when you haven't touched anything.

## Nothing in the log?

Check `config.incrementally.log` first. Set it to `false` and you'll still get [notifications](INTERNALS.md#notifications).

Incrementally runs in development with reloading enabled, `reload_classes_only_on_change` on and Rails' polling or evented watcher. It sits out if you eager load the app, set `allow_concurrency` to `:unsafe` or set `config.incrementally.paths = []`. [Reloading on save](README.md#why-wait-until-you-hit-refresh) requires the evented watcher.

Did Rails' main autoloader load the file? [`config.incrementally.paths`](README.md#which-files-does-it-watch) takes absolute paths or paths relative to `Rails.root`. Putting a directory in that list doesn't make it an autoload path.

Which process loaded it? Patching your web server won't do anything for a separate worker or console.

Rails' unload lock covers work running through the Rails executor. Threads you start outside it can see an edit in progress.

## How can you tell whether it's Incrementally?

Run [`bin/rails incrementally:reload`](README.md#can-you-just-reload-the-whole-thing) and refresh. Did the answer change?

To repeat the edit with patching off, run `bin/rails incrementally:toggle`. Undo the edit, load the page, make the edit again and refresh. Run the same command to turn patching back on.

To take Incrementally out of the reload check altogether, set `config.incrementally.paths = []` in `config/environments/development.rb` and restart.

If you get a different answer, [please report what changed](README.md#contributing). Include the log line if you have it.
