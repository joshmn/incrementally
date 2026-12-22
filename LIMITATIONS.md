# Limitations

If you see `Full Rails reload` in your development log, the worst of it is usually that you waited for Rails to reload your app. You were doing that anyway.

If the log says `Patched` and you get the wrong answer, [please open an issue](README.md#contributing).

## It says `Patched`. Why does checkout still charge for shipping?

The cart calls `ShippingCalculator.free?` every time. Checkout saved a copy when the class loaded.

```ruby
FREE_SHIPPING = ShippingCalculator.method(:free?)
```

For a checkout class loaded by Rails' main autoloader in your app, [Incrementally can spot that](INTERNALS.md#what-could-still-go-wrong). Edit `free?` and you'll see a full reload with the filename and line where checkout saved the copy.

What if checkout picks the calculator and the method from a list of shipping rules?

```ruby
FREE_SHIPPING = calculator.method(rule_name)
```

Now you can get `true` from `ShippingCalculator.free?(5_000)` and `false` from `FREE_SHIPPING.call(5_000)`. Same cart, same $50 worth of stuff. Checkout still has the old method.

A value saved in a cache or calculated by a helper in a third file can slip through too.

**Put `# incrementally: off` at the top of `shipping_calculator.rb`.** It's tempting to put it in `checkout.rb`. How often are you saving `checkout.rb` when you're working on the shipping calculator?

Now when you edit the calculator, Rails reloads the app and a reloadable checkout class gets another chance to look up `free?`. If you saved that reference in an initializer, restart the process. A full Rails reload won't run your initializers again.

## Why did the whole app reload for a one-line change?

```text
[Incrementally] Full Rails reload (unsupported edit) app/controllers/orders_controller.rb:2 — extend can change method lookup or retain an old method
```

Line 2 is where Incrementally stopped. Your edit could be on line 200. The checks cover the whole file, both before and after the edit. If the log says `previous version`, you may have just deleted the very thing that triggered the reload.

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

If Rails sees two edits together and one needs a full reload, the whole app reloads once. Another watcher can also ask Rails for a reload. Try changing a route and a controller action at the same time.

## Why did the callback run again?

Incrementally runs `to_prepare` once per successful batch and skips the class unload callbacks. If you usually empty an array when the class unloads and append to it in `to_prepare`, have a look at that array after a few saves.

If a prepare callback raises, you'll see the exception. Rails gets a request for a full reload on the next check. Anything the callback already did, including writes to the database, can stick around.

In [Canvas LMS](benchmark/real-apps.md#what-happened-in-canvas-lms), editing `teacher?` caused a 500 because a callback tried to register permissions on a registry the app had already frozen. You can [leave that initializer's callbacks to Rails](README.md#what-if-a-to_prepare-block-needs-a-fresh-class). Only do this if the work can wait until the next full reload.

## It worked on the second refresh

With the evented watcher, the first request can beat the notification that you saved the file. Two saves can also arrive separately. [Changing the watcher timings](README.md#how-often-does-it-check-for-changes) can shorten the wait. The watcher has no way to know you're about to save another file.

The polling watcher compares each file's modification time, size and inode. If all three stay the same, it can miss the edit. Checking a lot of files also takes time on requests where you didn't change anything. [Sometimes adding the gem makes things slower.](benchmark/real-apps.md#what-happened-to-the-sign-in-page)

## Nothing in the log?

You'll need Ruby 3.4 or newer and Railties `>= 7.2.2.1, < 8.2`. Incrementally uses [Rails and Zeitwerk internals](INTERNALS.md#how-does-incrementally-get-in-there), so changes to either can affect which edits qualify.

Incrementally runs in development with reloading enabled, `reload_classes_only_on_change` on and Rails' polling or evented watcher. It sits out if you eager load, use a custom watcher, set `allow_concurrency` to `:unsafe` or set `config.incrementally.paths` to `[]`. By default it checks Ruby files loaded by Rails' main autoloader under `Rails.root`. [Adding a path](README.md#which-files-does-it-watch) doesn't make Rails autoload it.

Make sure you're looking at the process serving the request. Patching the web server won't change the code in a separate worker or console. Rails' unload lock covers work running through the Rails executor. Threads you start outside it can see an edit in progress.

If you turned off logging, the [notifications](INTERNALS.md#notifications) still fire.

## How can you tell whether it's Incrementally?

Run [`bin/rails incrementally:reload`](README.md#can-you-just-reload-the-whole-thing) and refresh. Did the answer change?

To try the same edit with patching off, run `bin/rails incrementally:toggle`. Undo the edit, load the page, make the edit again and refresh. Run the same command to turn patching back on. If you want to take the gem out of the reload check altogether, set `config.incrementally.paths = []` in the configure block in `config/environments/development.rb` and restart.

If you get a different answer, [please report what changed](README.md#contributing). Include the log line if you have it.
