# Incrementally

**Your Rails app is plenty fast the second time you hit refresh.**

Incrementally speeds up the first one. Edit a Ruby method in development and the gem can replace just that method, leaving the rest of your Rails app loaded.

| App | Rails | Incrementally |
|---|---:|---:|
| GitLab | 4,183 ms | **412 ms** (10.1×) |
| Discourse | 798 ms | **316 ms** (2.5×) |

That's the [median time from save to response](benchmark/real-apps.md#which-of-those-extra-25-models-got-faster) after editing one model method in each app.

Across 69 edits in GitLab, the wait added up to **4 minutes and 49 seconds**. With Incrementally, **27 seconds**.

## tl;dr

```sh
bundle add incrementally -g development
```

Restart your Rails server. Load a page, edit a method it calls, save and refresh.

Look for `[Incrementally] Patched` in `log/development.log`. If you see `Full Rails reload`, the same line tells you why.

Ruby 3.4+ · Railties `>= 7.2.2.1, < 8.2` · [Experimental](#drawbacks)

[Benchmark your app](#how-much-time-would-this-save-on-your-app) · [What can you edit?](#why-is-this-canadian-paying-for-shipping) · [Force a reload](#can-you-just-reload-the-whole-thing) · [Configuration](#configuration)

## How much time would this save on your app?

```sh
bin/rails incrementally:benchmark
```

The task boots your app with each reloader and makes 69 edits to a temporary class after two warmups. Your source files stay put. Here's one run in milliseconds.

| | Median | p95 | No edit |
|---|---:|---:|---:|
| Rails | 64.69 | 70.72 | 13.88 |
| Incrementally | **12.21** | **16.23** | 11.30 |

Have a look at `No edit`. With Incrementally, the first call after a save came within a millisecond of the second one.

The clock starts when the file hits disk and stops when the updated method returns. That includes your file watcher and `to_prepare`. The numbers up top also include a request to the app.

In a hurry? `bin/rails 'incrementally:benchmark[10]'` works too.

## Why is this Canadian paying for shipping?

You offer free shipping on orders of $50 or more. It says so right there at the top of the page.

Someone in Toronto has exactly $50 worth of stuff in their cart and you're charging them for shipping. You find this in `app/models/shipping_calculator.rb`.

```ruby
class ShippingCalculator
  def self.free?(subtotal_in_cents)
    subtotal_in_cents > 5_000
  end
end
```

Ah yes. You forgot the `=`.

Load the cart once **before** you fix it. Give Rails a chance to load the broken version.

```diff
-    subtotal_in_cents > 5_000
+    subtotal_in_cents >= 5_000
```

Save and refresh. Free shipping!

Of course, you'd have gotten free shipping without installing a gem. Have a look at `log/development.log`.

```text
[Incrementally] Patched ShippingCalculator.free? (app/models/shipping_calculator.rb) in 0.29ms
```

Without Incrementally, Rails unloads your reloadable classes. Now you get to wait for `Cart`, `LineItem`, `Product` and the cart controller to load all over again because you added an equal sign to `ShippingCalculator`.

That 0.29ms is how long it took Incrementally to figure out what changed and replace `free?`. The next time the controller called it, Ruby found the new method.

### Oh, free shipping is only available in Canada

Would've been nice to know that a minute ago.

```diff
-  def self.free?(subtotal_in_cents)
-    subtotal_in_cents >= 5_000
+  def self.free?(subtotal_in_cents, country:)
+    country == 'CA' && subtotal_in_cents >= 5_000
```

Now the controller has to change too.

```ruby
country = shipping_address.country_code
ShippingCalculator.free?(subtotal_in_cents, country:)
```

Save both files before you refresh. Incrementally can replace both methods in the same request.

* Moved `free?` into [a concern](INTERNALS.md#what-about-concerns) that six models use? Edit it once. All six get the new method.
* You can add private helpers, methods inside `class << self` and even [a whole new class](INTERNALS.md#how-about-a-whole-new-class) in its own file.
* Have a `before_save :calculate_tax` on `Order`? [Edit `calculate_tax`](INTERNALS.md#what-about-active-record) all afternoon. The callback stays registered once.

Save a change to a validation on `Order` along with your edit to `free?` and [Rails reloads the app once for both files](LIMITATIONS.md#why-did-the-whole-app-reload-for-a-one-line-change). You can go right back to editing `free?`.

## How about an actual shipping calculator?

Spree has one! The [Spree benchmark](benchmark/real-apps.md#spree-chatwoot-and-canvas-lms) actually edits `Spree::ShippingCalculator#available?`.

| App | Rails | Incrementally |
|---|---:|---:|
| Spree | 151 ms | **18 ms** (8.5×) |
| Gumroad | 376 ms | **32 ms** (11.7×) |
| Mastodon | 194 ms | **29 ms** (6.7×) |
| Chatwoot | 239 ms | **41 ms** (5.8×) |
| Canvas LMS | 1,023 ms | **49 ms** (20.7×) |

Same deal as GitLab and Discourse. One model method per app, 69 edits with each reloader. The median covers the last 66 saves, from the time the file hit disk until a temporary endpoint returned the updated value.

Spree ran in a small Rails app. Canvas needed [one setting](#what-if-a-to_prepare-block-needs-a-fresh-class). [Full results and setup](benchmark/real-apps.md).

## Drawbacks

**This is experimental. You can get the wrong answer.**

Say the cart calls `free?` every time. Checkout looked it up once when the class loaded and kept a copy. Now you have free shipping right up until you go to pay for it. Incrementally [catches some ways of doing that](LIMITATIONS.md#it-says-patched-why-does-checkout-still-charge-for-shipping). A dynamically chosen method can slip through.

* About those four seconds in GitLab. Only [26 of the 365 models in that sample](benchmark/real-apps.md#how-many-other-models-would-that-work-on) passed the source checks. Four seconds is a whole lot less interesting if you spend all day working on one of the other 339.
* A full reload can take longer. You paid for Incrementally to check the edit and still had to wait for Rails. [That happened on Maybe's sign-in page.](benchmark/real-apps.md#what-happened-to-the-sign-in-page)
* Incrementally runs `to_prepare` after a patch. If you append something to an array there and empty it when Rails unloads the class, [guess which part just got skipped](INTERNALS.md#what-about-to_prepare).

So go change a method in the file you've had open all morning. **Does the log say `Patched`?** That's the part a benchmark on a temporary class can't tell you.

### Can you just reload the whole thing?

```sh
bin/rails incrementally:reload
```

Refresh the page. Rails reloads the app even if you haven't saved anything. Your next edit can get patched again. If an initializer kept the old method, restart your server.

To turn patching off, run `bin/rails incrementally:toggle`. You'll get a full reload on the next request and whenever something changes. Run it again to turn patching back on. No restart either way.

### Can you tell it to leave one file alone?

Put `# incrementally: off` at the top of `shipping_calculator.rb`, below `# frozen_string_literal: true` if you have it.

It's tempting to put it in `checkout.rb`. How often are you saving `checkout.rb` while you're fixing the shipping calculator?

## Configuration

The gem works without an initializer. These settings go inside the configure block in `config/environments/development.rb`. Restart your server after changing them.

### Is there a keyboard shortcut?

Set `config.incrementally.shortcut = true` and load a local page. Press **⌘ + Shift + .** on a Mac or **Ctrl + Shift + .** on Windows or Linux. That's the period key. Rails reloads the app and the browser refreshes the page.

Already using that one? Set `config.incrementally.shortcut = 'KeyJ'` to use J instead. [Here's what gets added to the page.](INTERNALS.md#how-do-you-ask-for-a-full-reload)

### Which files does it watch?

By default, Incrementally can patch Ruby files loaded by Rails' main autoloader under `Rails.root`. To try it with just your controllers, set `paths`.

```ruby
config.incrementally.paths = ['app/controllers']
```

Set `config.incrementally.paths = []` to leave reloading entirely to Rails. To turn off just the logging, set `config.incrementally.log = false`.

### What if a `to_prepare` block needs a fresh class?

In Canvas LMS, Incrementally patched `TeacherEnrollment#teacher?` in half a millisecond.

The request returned a 500.

Canvas registers permissions in `to_prepare` and freezes the registry after initialization. The callback tried to register the same permissions all over again. On the same frozen hash.

[Here's what worked in Canvas.](benchmark/real-apps.md#what-happened-in-canvas-lms)

```ruby
config.incrementally.prepare_on_reload_only = ['config/initializers/permissions_registry.rb']
```

Rails still runs every `to_prepare` block in that file at boot and on full reloads. Incrementally skips them after a patch. Move any block you still need after a method edit to its own file first.

### How often does it check for changes?

Rails checks on every request if you're polling. With the evented watcher you can hit refresh before Rails has any idea you saved the file. If you're in the habit of hitting refresh twice, try this with the `listen` gem installed.

```ruby
config.file_watcher = ActiveSupport::EventedFileUpdateChecker
config.incrementally.latency = 0.01
config.incrementally.debounce = 0.01
```

Both are in seconds. `latency` controls how often the watcher delivers changes on systems that support it. `debounce` gives your editor a chance to finish announcing three times that you saved the file once.

### Using Lookbook?

```ruby
require 'incrementally/integrations/lookbook'
```

This lets [Lookbook refresh your previews](INTERNALS.md#lookbook) when Incrementally patches a component. Works with Lookbook `~> 2.3.11`, Rails' polling watcher and Lookbook's evented preview watcher.

## Contributing

If the log says `Patched` and you got the wrong answer, please open an issue. Include the method before and after, the request that calls it, your Ruby and Rails versions and which file watcher you're using.

Run `bundle install` and `bundle exec rake` from the gem directory.

[How it works](INTERNALS.md) · [Limitations](LIMITATIONS.md) · [Active Support notifications](INTERNALS.md#notifications)
