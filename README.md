# Incrementally

**Your Rails app is only fast the second time you hit refresh.**

Unfortunately, by then you've moved `puts 'here'` up three lines and saved the file again.

Incrementally is a code reloader for Rails that modifies code changes in memory instead of reloading all of it. 

It's fast:

| App | Rails | Incrementally |
|---|---:|---:|
| GitLab | 4,183 ms | **412 ms** (10.1×) |
| Discourse | 798 ms | **316 ms** (2.5×) |

That's the [median time from saving the file to getting a response](benchmark/real-apps.md#which-of-those-extra-25-models-got-faster) after changing one method on one model in each app.

Do that 69 times in GitLab and you've spent **4 minutes and 49 seconds** waiting. With Incrementally, **27 seconds**. That's enough time for espresso so maybe you want that.

## Speed run this mf

```sh
bundle add incrementally -g development
```

Restart your Rails server. Load a page, change some Ruby code it uses, save and refresh.

Have a look at `log/development.log`. You'll see what Incrementally patched, which files it registered for autoload or why Rails did a full reload.

Requires Ruby 3.4+, Railties `>= 7.2.2.1, < 8.2`, and this should be considered [experimental](#drawbacks).

* [Benchmark your app](#how-much-time-would-this-save-on-your-app) · 
* [What can you edit?](#the-lifecycle-of-an-edit)
* [Reload on save](#why-wait-until-you-hit-refresh)
* [Force a reload](#can-you-just-reload-the-whole-thing) 
* [Configuration](#configuration)

## How much time would this save on your app?

```sh
bin/rails incrementally:benchmark
```

That boots your app twice, once with each reloader. Each gets two warmups and 69 edits to a temporary Ruby class. Here's one run in milliseconds.

| | Median | p95 | No edit |
|---|---:|---:|---:|
| Rails | 64.69 | 70.72 | 13.88 |
| Incrementally | **12.21** | **16.23** | 11.30 |

Have a look at `No edit`: that's how long it took to call the method again without touching the file. With Incrementally the two medians were less than a millisecond apart. Cycles go vroom.

In a hurry? `bin/rails 'incrementally:benchmark[10]'` works too. Or `1` I guess. Default is 69.

## The lifecycle of an edit

You offer free shipping on orders of $50 or more. At $50.01, shipping's free. At $50, you're charging for shipping.

```diff
 class ShippingCalculator
   def self.free?(subtotal_in_cents)
-    subtotal_in_cents > 5_000
+    subtotal_in_cents >= 5_000
   end
 end
```

### What does Rails do when you save that file?

On the next request, Rails asks its file watcher if anything changed. The answer is `true`. How much of `ShippingCalculator` changed? Rails didn't ask.

Rails unloads the constants its main autoloader manages. Zeitwerk loads them again as your code references them.

So you get to wait for `CartsController`, `Cart`, `LineItem`, `Product` and `ShippingCalculator` to load all over again because you forgot an equal sign.

### What does Incrementally do?

```text
[Incrementally] Patched ShippingCalculator.free? (app/models/shipping_calculator.rb) in 0.29ms
```

Incrementally compares the Ruby files you saved with the versions Rails loaded. Here, all that changed was `free?`. It replaces that one method on the existing `ShippingCalculator` class and you get free shipping.

### What if you added a whole class?

Put `ShippingZone` in `app/models/shipping_zone.rb`, use it in `Product` and have the controller show the shipping zone. Save all three files and refresh once.

Incrementally can [register the new file with Zeitwerk](INTERNALS.md#how-about-a-whole-new-class) and patch the model and controller together. The first time you use `ShippingZone`, Zeitwerk loads it.

You can also add controller actions, change a method's arguments and its callers across files, or edit [a concern](INTERNALS.md#what-about-concerns) that half your models use.

### So what still gets a full reload?

Funny enough, you can add a whole class and still need a full reload to change one constant. Even a new class can [get ruled out by a mutable constant](INTERNALS.md#when-does-rails-take-over).

Your model can have a `belongs_to :order` and a dozen validations. Change [an association or a validation](INTERNALS.md#what-about-active-record), rename a class or delete a file and [Rails handles the whole batch once](LIMITATIONS.md#why-did-the-whole-app-reload-for-a-one-line-change).

## How about an actual shipping calculator?

As it turns out, Spree has a `ShippingCalculator`! The [Spree benchmark](benchmark/real-apps.md#spree-chatwoot-and-canvas-lms) edits `Spree::ShippingCalculator#available?`.

| App | Rails | Incrementally |
|---|---:|---:|
| Spree | 151 ms | **18 ms** (8.5×) |
| Gumroad | 376 ms | **32 ms** (11.7×) |
| Mastodon | 194 ms | **29 ms** (6.7×) |
| Chatwoot | 239 ms | **41 ms** (5.8×) |
| Canvas LMS | 1,023 ms | **49 ms** (20.7×) |

Same deal as GitLab and Discourse. One model method per app, 69 edits with each reloader. The median covers the last 66 saves, from the time the file hit disk until a temporary action returned the updated value.

Spree ran in a small Rails app. Canvas needed [a little help](#what-if-a-to_prepare-block-needs-a-fresh-class). [Full results and setup](benchmark/real-apps.md).

## Drawbacks

**This is experimental. You can get the wrong answer.**

Say the cart calls `free?` every time. Checkout looked it up once when the class loaded and kept a copy of the method. You now have free shipping right up until you go to pay for it.

Incrementally can [spot `ShippingCalculator.method(:free?)`](LIMITATIONS.md#it-says-patched-why-does-checkout-still-charge-for-shipping). Good luck figuring out which method `calculator.method(rule_name)` saved.

* About those four seconds in GitLab. Only [26 of the 365 models in that sample](benchmark/real-apps.md#how-many-other-models-would-that-work-on) passed the source checks. Four seconds is a whole lot less interesting if you spend all day working on one of the other 339.
* You can actually make your app slower by installing this gem. [In Maybe](benchmark/real-apps.md#what-happened-to-the-sign-in-page), you paid for Incrementally to check the edit and still had to wait for Rails to reload the app.
* Incrementally runs `to_prepare` after a patch. If you append something to an array there and empty it when Rails unloads the class, [guess which part just got skipped](INTERNALS.md#what-about-to_prepare).

So go edit the file you've had open all morning. **Did Rails have to reload your app?** That's the part `bin/rails incrementally:benchmark` can't tell you.

### Can you just reload the whole thing?

```sh
bin/rails incrementally:reload
```

Refresh the page. You don't even have to save anything. Your next edit can get patched again.

Want Rails to handle all your edits for a while? Run `bin/rails incrementally:toggle`. You'll get a full reload on the next request and whenever something changes. Run it again to turn patching back on.

If you saved a copy of the method in an initializer, restart your server.

### Can you tell it to leave one file alone?

Put `# incrementally: off` at the top of `shipping_calculator.rb`, below `# frozen_string_literal: true` if you have it.

It's tempting to put it in `checkout.rb`. How often are you saving `checkout.rb` while you're fixing the shipping calculator?

## Configuration

All of this is optional. Put any settings you need inside the configure block in `config/environments/development.rb` and restart your server.

### Is there a keyboard shortcut?

Set `config.incrementally.shortcut = true` and load a local page. For a full reload, press **⌘ + Shift + .** on a Mac or **Ctrl + Shift + .** on Windows or Linux. That's the period key.

Already using that one? Set `config.incrementally.shortcut = 'KeyJ'` to use J instead. [Here's what gets added to the page.](INTERNALS.md#how-do-you-ask-for-a-full-reload)

### Which files does it watch?

By default, Incrementally can patch Ruby files loaded by Rails' main autoloader under `Rails.root`. Say you'd like to try it with just your controllers.

```ruby
config.incrementally.paths = ['app/controllers']
```

Set `config.incrementally.paths = []` to leave reloading entirely to Rails. If you're just tired of hearing about it, `config.incrementally.log = false`.

### What if a `to_prepare` block needs a fresh class?

In Canvas LMS, Incrementally patched `TeacherEnrollment#teacher?` in half a millisecond.

The request returned a 500.

Canvas registers permissions in `to_prepare` and freezes the registry after initialization. The callback tried to register the same permissions all over again. On the same frozen hash.

[Here's what worked in Canvas.](benchmark/real-apps.md#what-happened-in-canvas-lms)

```ruby
config.incrementally.prepare_on_reload_only = ['config/initializers/permissions_registry.rb']
```

Rails still runs every `to_prepare` block in that file at boot and on full reloads. Incrementally skips them after a patch. If there's a block in there you *do* want to run after editing a method, give it its own file first.

### How often does it check for changes?

On every request if Rails is polling.

With the evented watcher you can hit refresh before Rails has any idea you saved the file. If you're in the habit of hitting refresh twice, try this with the `listen` gem installed.

```ruby
config.file_watcher = ActiveSupport::EventedFileUpdateChecker
config.incrementally.latency = 0.01
config.incrementally.debounce = 0.01
```

Both are in seconds. `latency` controls how often the watcher delivers changes on systems that support it. `debounce` gives your editor a chance to finish announcing three times that you saved the file once.

### Why wait until you hit refresh?

Rails polls by default. To reload on save, install `listen`, set `config.file_watcher` as shown above and add `config.incrementally.eager_reload = true` to `config/environments/development.rb`. You can skip the timing settings.

If you turn on eager reloading with a different watcher, Incrementally raises an error at boot. It leaves your watcher alone.

Save the file and watch the log. By the time you switch back to your browser, Incrementally may have already patched the code and run `to_prepare`. Even if you never hit refresh. [That's why it's off by default.](INTERNALS.md#what-happens-between-save-and-refresh)

If the edit needs a full reload, Rails can unload the classes early too. Your request still pays to load the ones it uses. And if you beat the file watcher, you can still get the old answer.

### Using Lookbook?

```ruby
require 'incrementally/integrations/lookbook'
```

This lets [Lookbook refresh your previews](INTERNALS.md#lookbook) when Incrementally patches a component. Works with Lookbook `~> 2.3.11`, Rails' polling watcher and Lookbook's evented preview watcher.

## Contributing

If the log says `Patched` and you got the wrong answer, please open an issue. Include the method before and after, the request that calls it, your Ruby and Rails versions and which file watcher you're using.

Run `bundle install` and `bundle exec rake` from the gem directory.

[How it works](INTERNALS.md) · [Limitations](LIMITATIONS.md) · [Active Support notifications](INTERNALS.md#notifications)
