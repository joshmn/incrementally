# How does Incrementally work?

You saved `shipping_calculator.rb`. What did `ShippingCalculator.free?` look like a second ago?

Little late to go looking for it on disk.

When Rails' main autoloader loads a class or module, [Registry](lib/incrementally/registry.rb) keeps the object, the source and the file metadata. After a successful patch, the version you just saved becomes the one to compare against next time.

## How does Incrementally get in there?

There's no `config.code_reloader`. During boot, [RailsAdapter](lib/incrementally/rails_adapter.rb) briefly takes over as the file watcher factory. It checks where Rails defined the callback and the reload check, supplies a [CodeReloader](lib/incrementally/code_reloader.rb) for application code and puts the configured watcher back. Another gem can watch the exact same files and keep its own watcher.

[Rails asks](https://github.com/rails/rails/blob/main/railties/lib/rails/application/finisher.rb) whether anything changed.

```ruby
app.reloaders.map(&:updated?).any?
```

[ReloadCheck](lib/incrementally/reload_check.rb) keeps track of *who* said yes. Just `CodeReloader`? Take Rails' unload lock, try the patch and run the prepare callbacks before letting go. Did the [routes reloader](https://github.com/rails/rails/blob/main/railties/lib/rails/application/routes_reloader.rb) say yes too? Why replace a method on a class Rails is about to unload anyway?

The [view reloader](https://github.com/rails/rails/blob/main/actionview/lib/action_view/cache_expiry.rb) is different. All it does is clear the template cache. Change a template and Incrementally clears that cache and leaves your classes alone. Save a method along with it and the method gets patched first. If the patch doesn't work out, Rails reloads everything once. If you keep [ViewComponent](https://viewcomponent.org) classes in a view directory, [Views](lib/incrementally/views.rb) lets Rails handle template changes. Those can compile the template into the class.

On a full reload, `CodeReloader#execute` clears the watcher and registry and calls the block Rails supplied. `Rails.application.reloader.reload!` still works. Calling `updated?` alone never replaces a method.

Your page fires off three requests while Rails is reloading. Rails would reload the app for each one. Incrementally holds the unload lock until the first reload finishes, then the others check again. Nothing changed, so they get on with it.

## What happens between save and refresh?

[Polling](lib/incrementally/watch_set.rb) compares modification time, size and inode on each check. It only lists the files again when a folder's modification time changes. [Poller](lib/incrementally/poller.rb) does the same for your templates. With the evented watcher, [FileEvents](lib/incrementally/file_events.rb) keeps the filenames Listen reports. Incrementally used to get that list and then scan the entire app to find out which files changed. [That took a while.](benchmark/real-apps.md#earlier-runs)

`latency` goes to Listen. Some adapters ignore it. `debounce` replaces Listen's callback delay. Each event restarts the timer until the batch is ready. Zero skips the wait. A request that beats the timer can get the previous version.

With [reloading on save](README.md#why-wait-until-you-hit-refresh), [EagerReload](lib/incrementally/eager_reload.rb) runs `app.reloader.wrap {}` on a thread inside the Rails executor and unload lock. If a request handled the edit first, there's nothing left to do. Save during a reload and the thread checks again before exiting.

That can run `to_prepare` three times in three saves before you make a single request. Each development process that sees the edits can do it. Errors go to the log and leave a full reload pending. The thread leaves manual reloads to the next regular check.

## What gets replaced?

[Source](lib/incrementally/source.rb) parses both versions with Prism. The whole batch has to pass before [Patch](lib/incrementally/patch.rb) replaces anything. The constant must still point to the recorded object. An existing method's owner, file, line and parameters have to agree with the *previous* definition. You just added `country:`. Ruby shouldn't know about it yet.

Incrementally reopens the class or module with the original nesting. Ask for `PREFIX` inside `module Catalog` followed by `class Label`, then try it in `class Catalog::Label`. You can get two very different answers.

The filename, frozen string literal directive and method visibility carry over, including inside [`class << self`](lib/incrementally/patchables/singleton_class.rb). Add three lines above an otherwise untouched method and it gets replaced too. You'd like the backtrace to point to the right line.

Only edited a comment? If the code is on the same lines as before, there's nothing to replace and `to_prepare` doesn't run. Changing a directive like `# frozen_string_literal: true` counts as changing the code.

If applying the patch raises, the registry tries to restore the old methods and remove new ones in reverse order. Rails gets the whole batch.

### How about a whole new class?

[Autoload](lib/incrementally/autoload.rb) asks Zeitwerk which constant belongs in the new file, checks the source and registers the autoload. This needs an existing autoload directory, a top-level or already loaded namespace and a private Zeitwerk API. A name mismatch, a collision or a missing API means a full reload.

Save `exchange.rb` and a controller that calls `Exchange.code`. In [Discourse](benchmark/real-apps.md#can-you-beat-the-file-watcher) Listen sent two notifications. All 23 times.

* **New file first.** For a batch of additions, Incrementally checks loaded files for edits already on disk. A late notification for the same source does nothing.
* **Controller first.** If a new constant reference doesn't resolve, Incrementally checks Zeitwerk's expected paths for the missing file. Ordinary edits skip that lookup.

### What about a file Rails hasn't loaded?

You edited `Refund` and nothing has used it since the server started. There's no old version in memory to replace. If Zeitwerk is still waiting to autoload it from that file, Incrementally leaves it alone and you get the new version when something finally asks for it.

`db/schema.rb` isn't autoloaded. Change it and Rails reloads the app.

### When does Rails take over?

Changing [a declaration, a constant or the shape of the class](LIMITATIONS.md#why-did-the-whole-app-reload-for-a-one-line-change) means running the class body again. That's Rails' job.

What about the lines you didn't change? Rails already ran them. `validates`, `helper_method`, `include`, `RATES = {}` and that macro you wrote in 2019 can all stay. What matters is whether one of them kept an old method or its result.

* `RATES[:us] ||= base_rate` already ran. Edit `base_rate` and you'd still get the old rate, so Rails reloads. Edit something else in the file and it gets patched.
* `has_widget :cart` runs `has_widget` when the class loads. Edit `has_widget` and every class that called it needs to run it again.
* A macro that wraps `price` leaves Ruby with a different `price` than the one in your file. Incrementally checks what's actually there first.
* `attr_reader :price` and `def price` both define `price`. The last one wins. Patch just the `def` and it wins every time.
* `Currency.symbol` already did `@symbol ||= 'USD'`. Change the method to return `'EUR'` and you can still get `'USD'`. Other methods in the file can still be patched.
* `module_function` makes a second copy of each method. Rails reloads.

### What about controller callbacks?

`before_action :load_cart` keeps the name. Redefine `load_cart` and Rails calls the new method. No need to register the callback twice. `before_action { load_cart }` works too. Change the callback itself and Rails reloads.

Add a public action and Rails clears the controller's action list. Its children can have their own copies. Incrementally clears those too, or you can call the method just fine and get `ActionNotFound` in the browser.

### What about Active Record?

Edit `send_receipt` with `after_commit :send_receipt` or `after_commit { send_receipt }` and the customer still gets one receipt. Edit the block itself and Rails reloads. Same goes for the query in a scope or association.

`maximum: max_length` called `max_length` once, when the class loaded. Edit that method and you'll get a full reload. Same for `self.table_name` and any helper it calls. The test app happily reported the new table name and queried the old table.

### What about concerns?

Editing `Order`? `include Shippable` already happened. It can stay.

Editing `Shippable`? Its `included` block already ran on every class that uses it. Change a method and they all get the new one. Change the block, or a method the block calls, and Rails takes over.

Methods in `class_methods do` belong to `Shippable::ClassMethods`. That's why the log says `Shippable::ClassMethods#free?` when you called `Order.free?`. Adding public methods can also invalidate action lists on controllers, mailers and Action Cable channels.

## What could still go wrong?

An existing cart gets the new method the next time you call it. This doesn't.

```ruby
FREE_SHIPPING = ShippingCalculator.method(:free?)
```

[Captures](lib/incrementally/captures.rb) checks for saved references in loaded app files, even outside your patch paths. Limit patches to models and a controller can still have a copy. It looks at aliases, constants, class state, calls in the class body and macros that look up a method by the name you pass. Two classes with the same short name can trigger an unnecessary reload. It can't see what a gem saved.

What about `@total ||= ShippingCalculator.total(cart)` in a presenter? The presenter is gone by the next request and so is `@total`. [Lifetime](lib/incrementally/lifetime.rb) looks for anything that could keep the presenter around, like a constant, class state, a global, a validator or another object that's being kept. If it finds one, Rails reloads. It only trusts plain objects and a few Rails base classes. It can't see a presenter you stored from an initializer or a gem.

[What if checkout did `calculator.method(rule_name)`?](LIMITATIONS.md#it-says-patched-why-does-checkout-still-charge-for-shipping)

## What about `to_prepare`?

`Rails.application.reloader.prepare!` runs once after a batch replaces methods or registers autoloads. No changes, no callbacks. The classes are still there, along with anything the callbacks left on them last time.

With [`prepare_on_reload_only`](README.md#what-if-a-to_prepare-block-needs-a-fresh-class), the adapter subclasses the app reloader at boot. It calls `skip_callback` on the subclass for blocks whose source file matches a configured path exactly. The original chain stays intact. Blocks registered later still run on patches.

If a callback raises, the exception gets through and the next check requests a full reload. The callback's side effects can stick around.

## How do you ask for a full reload?

[Controls](lib/incrementally/controls.rb) checks two files under `tmp/incrementally`. The [Rails tasks](README.md#can-you-just-reload-the-whole-thing) manage them for you.

* `once` stays until a reload succeeds. A job can beat your browser to it. With multiple workers, one can remove it before the others see it.
* `off` survives a restart. Each running process reloads once when it sees patching switch off, then hands changes to Rails.

[Shortcut](lib/incrementally/shortcut.rb) adds a [keydown listener](lib/incrementally/shortcut.js) to local HTML pages when [enabled](README.md#is-there-a-keyboard-shortcut). A same-origin POST to `/__incrementally__/reload` creates `once` before the browser refreshes. It skips streams, downloads and compressed responses and uses the Rails CSP nonce when available.

## Notifications

```ruby
ActiveSupport::Notifications.subscribe('patch.incrementally') do |event|
  Rails.logger.info(event.payload.slice(:changes, :autoloads, :duration_ms).inspect)
end
```

`patch.incrementally` fires once per batch, **before** `to_prepare`. `:changes` and `:autoloads` group methods and new constants by filename. You also get `:paths`, `:methods` and `:duration_ms`. The timer covers checking and applying the edit.

`fallback.incrementally` fires once when Rails takes over. Count by `:reason` (`:unsupported_edit`, `:class_state`, `:opted_out`, `:other_watcher`, `:manual_reload`, `:disabled`, etc.). `:paths` can be empty. When available, `:path` and `:line` point to the first problem. Lines start at 1. If `:previous` is true, check the old file.

`:detail` is for the log. The wording can change. Both events still fire with `config.incrementally.log = false`.

## Lookbook

If every change Lookbook saw was a Ruby component in the patch, [the integration](README.md#using-lookbook) runs Lookbook's preview callback after replacing the methods. Change the template too and Rails reloads.

## Adding a patch rule

Require the rule in [Patchables](lib/incrementally/patchables.rb) and add it to `RULES`. For declarations, follow [Delegation](lib/incrementally/patchables/delegation.rb). First match wins. A declaration without a rule can stay as long as it doesn't change. You need a rule if it generates a method that could compete with one in the file.

`check_overrides!` checks method edits. `check_addition!` can reject a new method. Raise `Incrementally::Unsupported` with a reason. For caches, [Channel](lib/incrementally/patchables/channel.rb) shows how `refresh` handles both additions and rollback.

Run `bundle exec rake`. The integration specs make the same edits and requests in two Rails processes with separate SQLite databases. Compare the responses, then check class identity. A full reload can give you the right answer and a passing test for a patch that never happened.
