# Incrementally

**Your Rails app is only fast the second time you hit refresh.**

Unfortunately, by then you've moved `puts 'here'` up three lines and saved the file again.

Incrementally reloads the Ruby code you change in development. If it can leave the rest of your Rails app alone, it does.

| App | Rails | Incrementally |
|---|---:|---:|
| GitLab | 4,183 ms | **412 ms** (10.1×) |
| Discourse | 798 ms | **316 ms** (2.5×) |

That's [how long it took to get a response after saving the file](benchmark/real-apps.md#which-of-those-extra-25-models-got-faster). One method on `RepositoryLanguage` in GitLab, one on `CustomEmoji` in Discourse. Median of the last 66 edits.

Add up all 69 edits in GitLab and you've spent **4 minutes and 49 seconds** waiting. With Incrementally, **27 seconds**. That's enough time for espresso so maybe you want that.

## Speed run this mf

```sh
bundle add incrementally -g development
```

Restart your Rails server. Pull up a page, stick a `puts 'here'` in a method you know it'll call, save and refresh.

Check `log/development.log` for what got patched, what got registered for autoload or why Rails reloaded the whole thing.

Requires Ruby 3.4+ and Railties `>= 7.2.2.1, < 8.2`. [This is experimental.](#drawbacks)

[What can you edit?](#the-lifecycle-of-an-edit) · [Force a reload](#can-you-just-reload-the-whole-thing) · [Reload on save](#why-wait-until-you-hit-refresh) · [Configuration](#configuration)

## How much time would this save on your app?

```sh
bin/rails incrementally:benchmark
```

Your app boots twice, once with each reloader. Two warmups and 69 edits to a temporary class apiece. Here's one run, in milliseconds, from saving the file to calling the updated method.

| | Median | p95 | No edit |
|---|---:|---:|---:|
| Rails | 64.69 | 70.72 | 13.88 |
| Incrementally | **12.21** | **16.23** | 11.30 |

`No edit` is the second call without touching the file. In this app, actually changing the method cost an extra 0.91 ms with Incrementally. Cycles go vroom.

Don't feel like sitting through 69 reloads? `bin/rails 'incrementally:benchmark[10]'` works too. Or `1`.

## The lifecycle of an edit

You offer free shipping on orders of $50 or more. Somebody orders exactly $50 worth of stuff and pays for shipping.

```diff
 class ShippingCalculator
   def self.free?(subtotal_in_cents)
-    subtotal_in_cents > 5_000
+    subtotal_in_cents >= 5_000
   end
 end
```

On the next request, Rails asks its file watcher if anything changed. The answer is `true`. How much of `ShippingCalculator` changed? Rails didn't ask.

Rails unloads the constants its main autoloader manages. Zeitwerk loads them again as you use them. So you get to wait for `CartsController`, `Cart`, `LineItem`, `Product` and `ShippingCalculator` to load all over again because you forgot an equal sign.

With Incrementally, `ShippingCalculator` is still there. Compare the Ruby you saved to the Ruby Rails loaded and there's one method to replace.

```text
[Incrementally] Patched ShippingCalculator.free? (app/models/shipping_calculator.rb) in 0.29ms
```

### What if you added a whole class?

Add `app/models/shipping_zone.rb`, use `ShippingZone` in `Product` and show the zone in the controller. Save all three files and refresh once.

Incrementally can [register `ShippingZone` with Zeitwerk](INTERNALS.md#how-about-a-whole-new-class) and patch the model and controller together. You can also add an action, change a method's arguments and its callers or edit [a concern](INTERNALS.md#what-about-concerns) half your models use.

### So what still gets a full reload?

Funny enough, you can add a whole class and still need a full reload to [change one constant](INTERNALS.md#when-does-rails-take-over).

Does `belongs_to :order` mean you can't patch a method on that model? Nope. `helper_method`, `include` or `RATES = {}`? Also nope. Did you just change the `belongs_to`? [Rails gets that one.](INTERNALS.md#what-about-active-record)

Same goes for changing a validation, renaming a class or deleting a file. Save any of those along with your method and [Rails reloads the whole thing once](LIMITATIONS.md#why-did-the-whole-app-reload-for-a-one-line-change).

## How about an actual shipping calculator?

Spree has one! The [Spree benchmark](benchmark/real-apps.md#spree-chatwoot-and-canvas-lms) edits `Spree::ShippingCalculator#available?`.

| App | Rails | Incrementally |
|---|---:|---:|
| Spree | 151 ms | **18 ms** (8.5×) |
| Gumroad | 376 ms | **32 ms** (11.7×) |
| Mastodon | 194 ms | **29 ms** (6.7×) |
| Chatwoot | 239 ms | **41 ms** (5.8×) |
| Canvas LMS | 1,023 ms | **49 ms** (20.7×) |

Same deal. One model method per app, 69 edits apiece. Median time from save to response for the last 66. A temporary controller action calls the method and returns the new value.

Spree ran in a small Rails app. Canvas needed [a little help](#what-if-a-to_prepare-block-needs-a-fresh-class). [Full results and setup](benchmark/real-apps.md).

## Drawbacks

**This is experimental. You can get the wrong answer.**

The cart calls `free?` every time. Checkout looked it up once when the class loaded and kept a copy. You've got free shipping right up until you go to pay for it.

Incrementally can [spot `ShippingCalculator.method(:free?)`](LIMITATIONS.md#it-says-patched-why-does-checkout-still-charge-for-shipping). Good luck figuring out which method `calculator.method(rule_name)` saved.

* Those benchmarks are from before 0.3.0. Back then only [26 of the 365 GitLab models in that sample](benchmark/real-apps.md#how-many-other-models-would-that-work-on) passed the source checks. The checks are a lot looser now. I haven't run them on GitLab again.
* [Maybe's sign-in page got slower.](benchmark/real-apps.md#what-happened-to-the-sign-in-page) You waited for Incrementally to check the edit and then for Rails to reload the app anyway.
* Incrementally runs `to_prepare` after a patch. If you append something to an array there and empty it when Rails unloads the class, [guess which part just got skipped](INTERNALS.md#what-about-to_prepare).

So go edit the file you've had open all morning. **Did Rails have to reload your app?** That's the part `bin/rails incrementally:benchmark` can't tell you.

### Can you just reload the whole thing?

```sh
bin/rails incrementally:reload
```

Refresh the page. You don't even have to save anything. Your next edit can get patched again.

Want Rails to handle all your edits for a while? `bin/rails incrementally:toggle` forces a full reload on the next request and leaves patching off. Run it again to turn it back on.

If you saved a copy of the method in an initializer, restart your server.

For just one file, put `# incrementally: off` at the top of `shipping_calculator.rb`, below `# frozen_string_literal: true` if you have it.

It's tempting to put it in `checkout.rb`. How often are you saving `checkout.rb` while you're fixing the shipping calculator?

## Configuration

You don't have to configure anything. Want the defaults in `config/environments/development.rb` so you can mess with them?

```sh
bin/rails incrementally:install
```

Run it again and it'll fill in any settings you're missing. It leaves your file watcher alone. Restart your server after changing a setting.

### Is there a keyboard shortcut?

Set `config.incrementally.shortcut = true` and load a local page. Press **⌘ + Shift + .** on a Mac or **Ctrl + Shift + .** on Windows or Linux for a full reload. That's the period key.

Already using that one? Set `config.incrementally.shortcut = 'KeyJ'` to use J instead. [Here's what gets added to the page.](INTERNALS.md#how-do-you-ask-for-a-full-reload)

### Which files does it watch?

By default, Ruby files under `Rails.root` that Rails' main autoloader loads. Want to try it on just your controllers?

```ruby
config.incrementally.paths = ['app/controllers']
```

Set `config.incrementally.paths = []` to leave reloading entirely to Rails. If you're just tired of hearing about it, `config.incrementally.log = false`.

### What if a `to_prepare` block needs a fresh class?

In [Canvas LMS](benchmark/real-apps.md#what-happened-in-canvas-lms), Incrementally patched `TeacherEnrollment#teacher?` in half a millisecond.

The request returned a 500.

Canvas registers permissions in `to_prepare` and freezes the registry after initialization. The callback tried to register the same permissions all over again. On the same frozen hash.

```ruby
config.incrementally.prepare_on_reload_only = ['config/initializers/permissions_registry.rb']
```

Every `to_prepare` block in that file still runs at boot and on full reloads. None run after a patch. If there's one you *do* want to run, give it its own file first.

### How often does it check for changes?

Every request by default. With the evented watcher you can hit refresh before Rails has any idea you saved the file. If you're in the habit of hitting refresh twice, try this with the `listen` gem installed.

```ruby
config.file_watcher = ActiveSupport::EventedFileUpdateChecker
config.incrementally.latency = 0.01
config.incrementally.debounce = 0.01
```

Both are in seconds. `latency` controls how often the watcher delivers changes on systems that support it. `debounce` gives your editor a chance to finish announcing three times that you saved the file once.

### Why wait until you hit refresh?

Install `listen`, set `config.file_watcher` as shown above and add `config.incrementally.eager_reload = true`. The timing settings are optional. Rails polls by default and you'll get an error at boot if you leave it that way.

Save the file and watch the log. Incrementally can patch your code and run `to_prepare` before you get back to your browser. Even if you never hit refresh. [That's why it's off by default.](INTERNALS.md#what-happens-between-save-and-refresh)

If Rails needs a full reload it can unload the classes early. Your request still pays to load the ones it uses. Beat the watcher and you can still get the old answer.

### Using Lookbook?

```ruby
require 'incrementally/integrations/lookbook'
```

This lets [Lookbook refresh your previews](INTERNALS.md#lookbook) when Incrementally patches a component. Works with Lookbook `~> 2.3.11`, Rails' polling watcher and Lookbook's evented preview watcher.

## Contributing

If the log says `Patched` and you got the wrong answer, please open an issue. Include the method before and after, the request that calls it, your Ruby and Rails versions and which file watcher you're using.

Run `bundle install` and `bundle exec rake` from the gem directory. [Run the benchmarks](benchmark/README.md).

[How it works](INTERNALS.md) · [Limitations](LIMITATIONS.md) · [Active Support notifications](INTERNALS.md#notifications)
