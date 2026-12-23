# How does Incrementally work?

If you're just here to get free shipping, [you were on the right page](README.md).

## What changed?

Rails already asks that question. The file watcher's answer is essentially `true`.

Well, *what* changed?

By the time the watcher tells you `app/models/shipping_calculator.rb` changed, you need a copy of `shipping_calculator.rb` from before you saved it. It's a little late to go looking for that on disk.

So when Rails' main autoloader loads a class or module, Incrementally hangs on to the object, the source and some information about the file. This applies to files under `config.incrementally.paths`. The default is `['.']`, relative to `Rails.root`. You can also use absolute paths. Adding a directory here doesn't make it an autoload path.

Say you limit patches to `app/models`. A controller can still save a copy of a model method. [Captures](lib/incrementally/captures.rb) checks for that in Ruby files the main autoloader loaded under the app root, including files outside the paths you chose.

This only happens in development with reloading enabled and `reload_classes_only_on_change` turned on. Incrementally sits out if you eager load, set `allow_concurrency` to `:unsafe`, use a custom file watcher or set `config.incrementally.paths` to `[]`.

## Who decides whether to reload the app?

Say you change `ShippingCalculator.free?` and add a route to `config/routes.rb`. Can Incrementally replace the method? Sure. What about the route?

Rails already has a [routes reloader](https://github.com/rails/rails/blob/main/railties/lib/rails/application/routes_reloader.rb). It also has a [view reloader](https://github.com/rails/rails/blob/main/actionview/lib/action_view/cache_expiry.rb). They're in `Rails.application.reloaders`. For application code Rails puts a file watcher in there and gives it a block that clears autoloaded constants.

Here's [how Rails decides whether to reload](https://github.com/rails/rails/blob/main/railties/lib/rails/application/finisher.rb).

```ruby
app.reloaders.map(&:updated?).any?
```

Before `any?` boils that down to a yes or no, there's a useful bit of information in there. Which reloader said yes?

[ReloadCheck](lib/incrementally/reload_check.rb) asks each reloader once. If only [CodeReloader](lib/incrementally/code_reloader.rb) says yes, `ReloadCheck` takes Rails' unload lock and calls `reload_incrementally`. A successful patch runs the prepare callbacks before releasing the lock. Otherwise Rails runs its usual callbacks and calls `execute` on `CodeReloader`. That clears the record of loaded files and calls the very same block Rails supplied.

The route and the shipping calculator go straight to a full reload. Why replace a method on a class Rails is about to unload anyway?

You can call `updated?` all day long without replacing a method. You can also call `Rails.application.reloader.reload!` and get a full reload even if the only thing you did was add the equal sign.

### How do you ask for a full reload?

[`bin/rails incrementally:reload`](README.md#can-you-just-reload-the-whole-thing) creates `tmp/incrementally/once`. The next Rails reload check sees it even if no watcher saw a change. After Rails unloads the classes and runs the prepare callbacks, [Controls](lib/incrementally/controls.rb) removes the file. If a callback raises, the request stays on disk. A job can get there before your browser. With multiple workers, don't count on every worker seeing a one-time request.

`bin/rails incrementally:toggle` creates or removes `tmp/incrementally/off`. Each running process that sees the switch go off reloads once to clear anything left over from a patch. The file survives a restart. The watcher keeps running and hands edits to Rails until you turn patching back on. You can create or remove either file yourself.

With [the shortcut enabled](README.md#is-there-a-keyboard-shortcut), [Shortcut](lib/incrementally/shortcut.rb) adds a [keydown listener](lib/incrementally/shortcut.js) before the closing body tag on local HTML pages in development. It leaves downloads, compressed responses and streams alone. The script uses the Rails content security policy nonce when available. If your policy blocks inline scripts, you can still use the command.

The default key is `Period`. You can supply another `KeyboardEvent.code` instead. The listener ignores repeats, editable fields and shortcuts the page already handled. It sends a local, same-origin POST to `/__incrementally__/reload` with a custom header. The middleware creates the same `once` file as the command and the browser reloads the page. Refreshing with the cache disabled does nothing special.

### How does Incrementally get in there?

There's no `config.code_reloader`. [RailsAdapter](lib/incrementally/rails_adapter.rb) temporarily supplies the file watcher factory during boot. It checks where Rails defined the callback and the reload check so another gem can watch the exact same files and keep its own watcher. As soon as Rails asks for the application watcher, the adapter puts the configured watcher back.

The adapter installs `ReloadCheck` as the application's reload check. That's where an edit can actually take effect. Both the boot hook and the check are Rails internals. There's nothing to put in your application's middleware stack.

## Which files changed?

### Polling

On each request the watcher compares the modification time, size and inode of each watched file with the previous snapshot. This gets expensive if you have a lot of files. You don't have to actually *use* any of them for it to get expensive.

### The evented watcher

Listen supplies the names of the files that changed, appeared or disappeared. Incrementally keeps that list. An earlier version got the list of files that changed and then went through all the files in the application to figure out which files changed. [That took a while.](benchmark/real-apps.md#earlier-runs)

Leave `latency` and `debounce` unset to keep Listen's defaults. Both take nonnegative numbers in seconds.

* `latency` goes to Listen. On macOS it controls how long FSEvents can collect changes before delivering them. Some adapters ignore it.
* Setting `debounce` replaces Listen's callback delay. Each notification restarts the quiet period before the watcher reports the batch ready. Set it to `0` to skip the delay. Requests don't sleep through that wait. A request that comes in too soon can still get the previous version.

### What happens between save and refresh?

By default, nothing beyond collecting the filenames. Set `config.incrementally.eager_reload = true` with the evented watcher and [FileEvents](lib/incrementally/file_events.rb) starts a thread for the batch. Save again during the debounce period and the same thread waits a little longer. Save during a reload and it checks for another batch before it exits.

Polling only discovers the edit when something asks. If you enable eager reloading with polling or a custom watcher, Incrementally raises `ArgumentError` at boot.

[EagerReload](lib/incrementally/eager_reload.rb) enters the Rails executor and takes the unload lock. A request that's already using your classes gets to finish. If it handled the edit too, the thread has nothing left to do. Otherwise it calls `app.reloader.wrap {}`, which runs the same reload check as a request. Once the reload starts, a new request waits for it to finish.

This can run `to_prepare` on a background thread in each development process that sees the save. Three saves far enough apart can run it three times before you get back to your browser. If a callback raises, check the log. The next request tries a full reload. A failed full reload stays pending until it succeeds.

The thread leaves `tmp/incrementally/once` and `tmp/incrementally/off` to the usual reload check. The `incrementally:benchmark` task turns eager reloading off in its two test processes so it can time the reload itself.

### Two saves, one notification?

In Discourse, adding a class in one file and changing a controller to call it produced two separate notifications with both settings at 10ms. All 23 times.

Say you save `exchange.rb` and change the controller to call `Exchange.code`. Which file did the watcher report first?

* **The new class.** If the watcher reports only additions, Incrementally checks the metadata of files that have already loaded. If your controller changes are on disk, the patch can pick them up too. When the controller's notification finally arrives, the source already matches and there's nothing left to do.
* **The controller.** Replacing the method is easy. Now try calling it. `NameError`. Zeitwerk hasn't heard about `Exchange` yet! So if a method introduces a constant that doesn't resolve, Incrementally checks Zeitwerk's list of expected constant paths for a matching file before applying the edit. Getting that list can be expensive. An ordinary method edit that introduces no unresolved constants skips that step.

If the second notification arrives after the watcher reports a change but before Rails takes the files out of the queue, it joins the first one. A batch that's already ready stays ready. No extra 10ms.

The watcher can't know you're *going to* save the second file. A save in one file and a save in another aren't a transaction.

## Can the method just be replaced?

Under Rails' unload lock, Incrementally uses Prism to compare the old and new versions of each file. The entire batch has to pass before anything changes. The constant must still point to the same class or module. An existing method has to match the file, line and parameter list from the previous save.

Why the previous save? Say you just added `country:` to `free?`. Ruby shouldn't know about it yet. Ask Prism to find the method on disk and you'll get the one you just saved. Incrementally keeps the source Rails loaded, compares its signature with Ruby's and checks the replacement with `Prism.parse_success?` before applying it.

Ordinary instance methods, including private and protected ones, and public `def self.foo` methods are eligible. You can change the arguments, add a method and change the caller in the same batch.

Inside [`class << self`](lib/incrementally/patchables/singleton_class.rb), you can use ordinary method definitions and put `private`, `protected` or `public` on a line by itself. Incrementally reopens the singleton class so a private helper stays private and Ruby looks up constants in the same place. Open somebody else's singleton class and Rails handles the reload.

Say you change `Cart#total` to include shipping. The next call to `cart.total` picks up the change, even on a cart you already had. Ruby looks up the method on each call. No need to find every place in the app that calls `total`. [What if something already looked it up and kept it?](#what-could-still-go-wrong)

Incrementally reopens the class or module using the nesting in the file. `module Catalog` followed by `class Label` and `class Catalog::Label` can give you very different answers when you ask for `PREFIX`. The frozen string literal directive and original filename stay intact. Add a few lines above a perfectly good method and that method gets replaced too, so your backtrace points to the right place.

When you add a public action to a controller, Rails clears that controller's list of actions. A child controller that's already served a request can have its own copy of the list. The child responds to the new method and Rails will quite happily tell you the action doesn't exist. Incrementally clears the descendants' lists too.

### What about controller callbacks?

When you write `before_action :load_cart`, Rails hangs on to the name. Replace the private method `load_cart` and Rails calls it the way it always has. The `before_action` line never runs a second time.

For a loaded Rails controller, Incrementally checks [who defined the declaration and what you passed it](lib/incrementally/patchables/controller.rb). The supported callbacks are `before_action`, `after_action`, `around_action` and their append, prepend and skip variants with symbol names. You can use literal action names for `only:` and `except:`, symbols for `if:` and `unless:`, and a boolean for `raise:`. A `layout` declaration can take a literal string, symbol, `false` or `nil` and optional `only:` or `except:` lists.

Change the declarations or their order and Rails reloads the app. Blocks, computed arguments and custom implementations of those declarations also get a full reload. A `rescue` or `ensure` inside a method goes along with the rest of the method in a patch.

### What about Active Record?

Say you have `after_commit :send_receipt`. Change `send_receipt` all afternoon. The callback stays registered once and your customer still gets one receipt.

Same deal with `after_commit { send_receipt }`. Edit `send_receipt` and the block calls the new method. Edit the block and Rails reloads the app.

The comparison covers the whole declaration, including the query in `has_many :orders, -> { paid }`, `scope :paid, -> { where(paid: true) }` or `default_scope { order(:id) }`. Change the query, add a declaration, take one out or change the order and Rails gets to do the whole thing again.

Incrementally checks the arguments to associations, validations, callbacks, `enum` and `accepts_nested_attributes_for`. Literal values work. So does `validates :name, length: { maximum: MAX_LENGTH }` if `MAX_LENGTH = 100` appears earlier in the same class. `if: :paid?` works. With `if: -> { paid? }` Rails reloads the app.

You can use Rails' `delegate` in an ordinary class or module too. If you delegate `name` to `customer` and also define `name` yourself, Rails handles the reload.

Ever changed `self.table_name` and had Rails tell you the new table name while it happily queried the old one? That happened in the test app. Rails had already built the query using the old table. Files that override [cached model settings](lib/incrementally/patchables/model.rb) get a full reload, even if you only edited a helper in the same file.

Active Record also remembers whether you defined `self.default_scope`. Adding the override gets a full reload. Once Rails knows it's there, you can edit the method in place.

### What about concerns?

Say `Order` and `Subscription` both include `Shippable`. Change `Shippable#free?` and both pick up the edit. Ruby still looks up the method in the same module. Neither class has to include it again.

Put `free?` in a `class_methods do` block and Rails defines it on `Shippable::ClassMethods`. That's why the log says `Shippable::ClassMethods#free?` even though you called `Order.free?`. Writing out `module ClassMethods` works too. Ruby looks up constants differently in those two places, so Incrementally keeps the nesting you used.

Add a public action to a concern and Incrementally clears the list of actions on the controllers, mailers and Action Cable channels that use it. Otherwise you could call the method in the console and get `ActionNotFound` in the browser. A channel can just ignore the action altogether.

What if you're editing `Order`? For [`include Shippable`](lib/incrementally/patchables/mixin.rb), Incrementally looks for one matching module in the ancestors of `Order`. The module has to have loaded from a file Incrementally knows about and just supply instance methods. A custom inclusion hook or an `included` block sends that edit to Rails.

Editing `Shippable` itself is a different story. Say its [`included` block](lib/incrementally/patchables/concern.rb) registers `before_save :calculate_shipping`. You can edit `calculate_shipping` if Incrementally can verify the callback on the loaded models. That works with symbol names for `validate`, `before_save`, `after_save`, `before_create`, `after_create`, `after_commit` and the controller action callbacks. Change the block, pass options or use `prepended` and Rails reloads the app.

A class method that calls `before_action` on the controller gets a full reload too. Did that call already register something? Incrementally can't tell. Calls like `where(...)` and `self.where(...)` get caught by the same check unless the concern defines `where` in its own class methods.

### Where does a new patch rule go?

Start with [`Incrementally::Patchables`](lib/incrementally/patchables.rb). Require the file there and add the rule to `RULES`. This is internal to the gem. Your app doesn't have to register anything.

For a class declaration, follow [`Delegation`](lib/incrementally/patchables/delegation.rb). Return the expected owner from `declaration_owner` only for calls the rule recognizes. The first matching rule handles the call. Check the arguments in `record_arguments` and reserve any method names the declaration generates. At the end of the file every matching rule gets to check for conflicts.

Some rules never see a declaration. `check_overrides!` checks the file when a method changes. `check_addition!` can reject a new method before anything runs. Raise `Incrementally::Unsupported` with a reason and Rails gets the whole batch. `refresh` runs after a public method gets added and again if the patch has to remove it during rollback. [Channels](lib/incrementally/patchables/channel.rb) do just that.

### When does Rails take over?

* Delete or rename a method or file, change the superclass, change a constant or change the visibility of an existing method and Rails reloads the app.
* Other callbacks, aliases, custom method definition hooks and unrecognized class bodies trigger a full reload. Same goes for an existing file that hasn't loaded yet.
* Simple immutable constants can stay. A frozen array containing a hash still has a perfectly mutable hash in it unless you froze that too. Incrementally checks arrays and hashes all the way down.
* A heredoc has to fit inside the method you're editing. Say you write `def query = <<~SQL`. Ask Prism for the source of that method and you get `def query = <<~SQL`. Where's the query? On the next line. A patch would miss the very thing you changed, so Rails reloads the file.
* An `attr_reader :price` and a `def price` in the same class both define `price`. Whichever came last wins. Replacing just the `def` would make it win every time, so Rails sorts it out. Same goes for writers and accessors.
* If another watcher needs a reload, Rails gets to do the reload.

If a method replacement raises, Incrementally tries to put back the methods it already replaced and remove any it just added. Rails handles the reload. The lock covers code running through the Rails executor. You're responsible for coordinating any threads you run outside of it.

### What if the method memoizes the result?

Say `Currency.symbol` does `@symbol ||= 'USD'`. You've called it once. Now you change `'USD'` to `'EUR'`. Replace the method all day long and you'd still get `'USD'` back.

Incrementally checks both versions of the file for instance variables in class methods, class variables in any method and calls like `self.class.instance_variable_get(:@symbol)`. If any of those turn up and a method changed, Rails reloads the app. You'll see `Full Rails reload (class state)` in the log. Even if `Currency.symbol` does `@symbol ||= lookup` and you only changed `Currency.lookup` in the same file.

An ordinary instance method using `@symbol` can still be patched.

### How about a whole new class?

Put `ShippingZone` in `shipping_zone.rb` in an existing autoload directory. Incrementally asks Zeitwerk which constant it expects to find there, checks the source and registers the autoload. The first time you use `ShippingZone`, Zeitwerk loads it.

This works for simple classes and modules at the top level or in an already loaded namespace. It relies on an internal Zeitwerk API. If that's unavailable, the name doesn't match or the constant already exists, Rails handles the reload.

## What about `to_prepare`?

Suppose a prepare callback asks `ShippingCalculator` for the minimum order amount and puts it in the announcement bar. You change the method to return $75. It'd be nice if the announcement bar stopped telling people they get free shipping at $50.

By default, Incrementally calls `Rails.application.reloader.prepare!` once after replacing the methods and registering any new autoloads. Rails runs the blocks it already has. A save that changes nothing or a second notification for the same edit leaves those blocks alone. On a full reload Rails handles all of this itself.

If your callback does `ShippingCalculator.zones << :canada` and the array lives on the class, how many Canadas do you have after five edits? The class is still there. Whatever you put in the array last time is too. Make sure the callback can run more than once on the same objects.

If you set [`prepare_on_reload_only`](README.md#what-if-a-to_prepare-block-needs-a-fresh-class), Incrementally creates a subclass of the application's reloader for patches. At boot it checks the source file of each registered `to_prepare` block and calls `skip_callback` on the subclass for exact matches. Paths are relative to `Rails.root`. Rails keeps its original callback chain. Blocks added after installation still run on patches.

If a callback raises, you'll see the exception. The callbacks don't run again on that request. Incrementally asks Rails for a full reload on the next one. Anything the callback already did may have stuck around.

## What could still go wrong?

Say another class did this before you [fixed the free shipping thing](README.md#the-lifecycle-of-an-edit).

```ruby
FREE_SHIPPING = ShippingCalculator.method(:free?)
```

A `Method` holds on to the implementation Ruby found when you asked for it. You could change `free?` six times and still have a perfectly good copy of the first one.

When you edit `free?`, [Captures](lib/incrementally/captures.rb) looks for loaded files that could have kept it. The file above mentions `ShippingCalculator` and `free?`, so Prism gets a look at it. Rails reloads the app and checkout gets a new copy. The log points to the line that saved the method. No need to parse every file in the app that happens to contain `free?`.

The checks cover literal aliases and method references, calls in assignments to constants and instance or class variables, and [settings Rails can cache](lib/incrementally/patchables/model.rb). Change a helper that `free?` calls in the same file and Incrementally checks for callers that kept `free?` too. Two classes with the same short name can get you an unnecessary reload.

Now try `calculator.method(rule_name)`. Which calculator? What's in `rule_name`? A chain of calls through other files can hide the same information. [Here's when to turn off patching for the calculator.](LIMITATIONS.md#it-says-patched-why-does-checkout-still-charge-for-shipping)

## Notifications

```ruby
ActiveSupport::Notifications.subscribe('patch.incrementally') do |event|
  Rails.logger.info(event.payload.slice(:changes, :autoloads, :duration_ms).inspect)
end
```

You get one `patch.incrementally` event for the batch. `:changes` gives you the methods grouped by filename, `:autoloads` the new constants by filename. There's also `:paths`, `:methods` and `:duration_ms`. The time covers checking and applying the edits. The notification fires before `to_prepare`. Waiting for the watcher and serving the request are separate.

Subscribe to `fallback.incrementally` to find out when Rails takes over. You get one event for the batch, even when you changed several files.

* `:reason` is the category, e.g. `:unsupported_edit`, `:class_state`, `:opted_out` or `:other_watcher`. The development controls use `:manual_reload` and `:disabled`. Use this if you're counting reloads.
* `:paths` contains the known changed paths. Sometimes that's an empty array.
* `:path` and `:line` point to the first identifiable reason for the reload. The line numbers start at 1. When `:previous` is true, look at the version loaded before the edit.
* `:detail` is the explanation you see in the log. The wording can change. You still get the notification with logging turned off.

The development log uses an `ActiveSupport::LogSubscriber`. Set `config.incrementally.log = false` to turn it off. The notifications still fire.

## Lookbook

[The optional integration](README.md#using-lookbook) uses Lookbook's configured component directories and its internal preview reloader. If all the changes Lookbook saw were Ruby components in the patch, the integration runs Lookbook's preview callback after replacing the methods. Change the template too and you get a full reload.

This is specific to Lookbook `~> 2.3.11` with Rails polling and Lookbook using its evented preview watcher. Otherwise Lookbook does what it normally does.

## How do the tests work?

The integration specs boot two copies of a little Rails app in separate processes, each with its own SQLite database. One uses Incrementally. The other uses Rails' usual reloader. The specs make the same edits to both, issue the same requests and compare the responses. They also check which classes got unloaded and whether a request that's already running can see half of a two-file edit. The specs in `spec/integration/code_reloader_spec.rb` exercise the reload check outside a request, force a reload with an edit pending and check what happens to `to_prepare`.

Run `bundle exec rake` from the gem directory. For the numbers from Discourse and Maybe, see [the real app benchmarks](benchmark/real-apps.md).

### How much time does this save on a little Rails app?

The timings below predate support for `to_prepare`. The scripts use the version you have checked out. [Here's what the callbacks cost in Discourse and Maybe.](benchmark/real-apps.md#what-did-to_prepare-cost)

```sh
bundle exec ruby benchmark/reload.rb 40 0 1000 5000
```

The `40` is how many times to change a method and make two requests (one right after the edit, one without changing anything). The script does three warmups first. The other arguments tell it how many extra Ruby files to put in the app for each run.

On one run here the median request after an edit took 7.06ms with Rails and 1.29ms with Incrementally. Add 5,000 files and those numbers go up to 58.81ms and 24.76ms. The request never even loads any of those 5,000 files. The polling watcher still has to check them.

### What if the request actually uses some of those classes?

```sh
bundle exec rake benchmark:edits
```

That puts 1,000 extra Ruby files in the app and looks up 250 of those classes on every request. When Rails unloads them, the next request has to load all 250 again.

Here's one run on a Mac with Ruby 3.4.13 and Rails 8.1.4.1. These are the first requests after each edit with Rails' polling watcher, in milliseconds. Logging was on.

| What changed | Rails p50 | Incrementally p50 | Rails p95 | Incrementally p95 |
|---|---:|---:|---:|---:|
| Changed the return value | 29.34 | 5.07 | 33.20 | 6.01 |
| Changed a keyword argument and its default | 29.26 | 5.00 | 31.15 | 5.94 |
| Added a private method and called it | 28.93 | 5.44 | 31.09 | 7.16 |
| Added a class in a new file and called it | 29.39 | 5.32 | 31.83 | 5.85 |
| Changed a constant | 29.48 | 38.40 | 34.79 | 51.75 |

That last one's worth pointing out. Incrementally did the work to figure out if it could replace the method, decided it couldn't, and Rails had to reload everything anyway. That added 8.92ms at the median.

The `silent` rows in the output run the same edits with `config.incrementally.log = false`. For the first four edits, turning off the log subscriber moved the median by about a tenth of a millisecond or less. The test app logs to memory. Writing to your terminal may be a different story.

### How long after saving does the change show up?

For this run the script used the evented watcher, changed the return value again and waited for the watcher before making the request.

| Watcher | Request p50 | Save through response p50 | Save through response p95 |
|---|---:|---:|---:|
| Rails | 26.87ms | 179.91ms | 255.39ms |
| Incrementally, defaults | 1.46ms | 125.04ms | 199.31ms |
| Incrementally, 10ms latency and 10ms debounce | 2.21ms | 42.23ms | 51.86ms |

The request itself took about a millisecond longer with those settings. The response still arrived 82.81ms sooner at the median because the file watcher reported the change so much sooner. The total includes that wait and the trip to and from the test process. It doesn't include a browser or a network request.

To change the sample count, the number of extra files or how many of those classes the request uses, run the script directly.

```sh
bundle exec ruby benchmark/edits.rb 69 1000 250
```

Pass a fourth argument with a new filename if you want the individual samples as JSON Lines. Each row in these two tables uses 69 edits after three warmups. The script rotates the order of the runs, checks that each response contains the new value and makes another request without saving anything. It also checks which methods got replaced, which classes were registered for autoload and how often Rails unloaded the app.
