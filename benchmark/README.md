# Benchmarks

To time a reload [in your own app](../README.md#how-much-time-would-this-save-on-your-app), run `bin/rails incrementally:benchmark`. The [GitLab, Discourse and other app timings](real-apps.md) include a request. The scripts here use a little Rails app so you can decide exactly how much work that request does.

Run these from the gem directory. The numbers below predate `to_prepare` on patches. The scripts use your checkout. [Here's what those callbacks cost.](real-apps.md#what-did-to_prepare-cost)

## How much does it cost to watch 5,000 files you never use?

```sh
bundle exec ruby benchmark/reload.rb 40 0 1000 5000
```

After three warmups, change a method 40 times. Make a request after each edit and another without touching anything. Repeat with 0, 1,000 and 5,000 extra Ruby files.

With no extra files the median request after a save took 7.06ms with Rails and 1.29ms with Incrementally. With 5,000 files, 58.81ms and 24.76ms. The request never loaded a single one of them. The polling watcher still had to check.

## What if the request uses 250 of them?

```sh
bundle exec rake benchmark:edits
```

1,000 extra files this time. The request looks up 250 of those classes. Unload them and you get to load all 250 again.

First request after each edit, in milliseconds, with polling and logging on. Mac, Ruby 3.4.13 and Rails 8.1.4.1.

| What changed | Rails p50 | Incrementally p50 | Rails p95 | Incrementally p95 |
|---|---:|---:|---:|---:|
| Changed the return value | 29.34 | 5.07 | 33.20 | 6.01 |
| Changed a keyword argument and its default | 29.26 | 5.00 | 31.15 | 5.94 |
| Added a private method and called it | 28.93 | 5.44 | 31.09 | 7.16 |
| Added a class in a new file and called it | 29.39 | 5.32 | 31.83 | 5.85 |
| Changed a constant | 29.48 | 38.40 | 34.79 | 51.75 |

Changing a constant cost an extra 8.92ms at the median. Incrementally checked the edit and Rails had to reload the whole app anyway.

The `silent` runs set `config.incrementally.log = false`. For the first four edits that moved the median by about a tenth of a millisecond or less. The test app logs to memory. Your terminal may be a different story.

## How long did the watcher take?

Same return value edit with the evented watcher. The script waited for the watcher before making the request.

| Watcher | Request p50 | Save through response p50 | Save through response p95 |
|---|---:|---:|---:|
| Rails | 26.87ms | 179.91ms | 255.39ms |
| Incrementally, defaults | 1.46ms | 125.04ms | 199.31ms |
| Incrementally, 10ms latency and 10ms debounce | 2.21ms | 42.23ms | 51.86ms |

With both settings at 10ms the request took about a millisecond longer. You still got the answer 82.81ms sooner at the median. Save to response includes the wait and the round trip to the test process. No browser or network request.

To change the number of edits, extra files or classes the request uses, in that order, run the script directly.

```sh
bundle exec ruby benchmark/edits.rb 69 1000 250
```

Pass a new filename as a fourth argument for individual samples in JSON Lines. Each row in both tables used 69 edits after three warmups. The script rotates the runs, checks the new value and makes a second request without saving. It also checks which methods changed, which classes got registered for autoload and how often Rails unloaded the app.

## Would more edits qualify if you ignored the rest of the class?

[312 models instead of 115.](generic/README.md) You could also get two different prices for the same thing in one request.
