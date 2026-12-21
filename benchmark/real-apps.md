# How much faster is it?

Depends on what you changed. [GitLab took a little over three seconds to return a 404](#mastodon-gumroad-and-gitlab). With Incrementally the same 404 took about 350ms. On one page in Maybe, just adding the gem made things slower.

These are development requests on a Mac. Each app ran with its own Gemfile and a temporary database. Gumroad used MySQL. The rest used PostgreSQL. The benchmarks had a separate Redis server. Incrementally ran with its default paths and logging on.

When you start the clock matters.

* **Request** starts when the Rack app gets the request and ends when it returns the response.
* **Save to response** starts as soon as the script finishes writing the files. It includes the wait for the watcher to see the edit before the request starts. It doesn't include a browser, a network round trip or the time it takes you to hit refresh.

Unless otherwise noted, each run had 23 edits of each kind and two requests per edit. One to see the change and one without touching anything. The benchmark checked every response and left the first three pairs out of the timings. Times are medians in milliseconds except where marked. Each configuration ran separately on a development machine under varying load.

## What if you change a method on a model?

Gumroad's `BillingDetail` has a `belongs_to`, four calls to `validates` and a method that checks whether your billing address is in the United States. One of those validations even says `if: :us_address?`.

Across 23 edits to `us_address?`, the median request after a save took about 323ms with Rails and 26ms with Incrementally.

Each app got a temporary `GET /model_probe` action and one model that looked like a good candidate for patching. The action builds a record, calls the method and returns the answer along with the number of validators on `id`. It never saves the record or runs its validations. Each edit sticks a different string next to the answer. Otherwise that's an awful lot of requests to find out whether `"US" == "US"`.

| Method | Reloader | Request after saving | Request p95 | Next request | Save to response |
|---|---|---:|---:|---:|---:|
| Maybe `Import::Row#tags_list` | Rails | 75.48 | 111.39 | 15.73 | 75.48 |
|  | Incrementally | 14.02 | 22.49 | 11.86 | 14.02 |
| Mastodon `Conversation#to_param` | Rails | 165.76 | 188.62 | 20.17 | 165.76 |
|  | Incrementally | 22.02 | 27.27 | 19.24 | 22.02 |
| Gumroad `BillingDetail#us_address?` | Rails | 322.62 | 398.29 | 24.41 | 322.62 |
|  | Incrementally | 25.87 | 40.84 | 25.18 | 25.87 |
| Discourse `BadgeGrouping#system?` | Rails | 576.64 | 639.43 | 2.92 | 735.83 |
|  | Incrementally | 82.79 | 100.58 | 2.60 | 313.98 |
| GitLab `UserAgentDetail#submittable?` | Rails | 2978.52 | 3354.34 | 17.46 | 3152.67 |
|  | Incrementally | 197.11 | 216.34 | 7.38 | 333.64 |

On Discourse it took about 231ms for the watcher to report the change to `system?`. The request itself took 83ms. If you're timing this at home, start the clock when you save the file.

All 115 method edits patched in place. Adding `validates :id, presence: true` to each model and taking it back out triggered two full reloads. The validator count went up by one and back down. The next method edit patched in place. The benchmark checked all 500 responses, class identity, patch notifications and how often Rails ran `to_prepare`.

The app revisions and Ruby and Rails versions are listed below, along with [the database and query analyzer changes in GitLab](#why-a-404). The first GitLab attempt timed out waiting for the watcher to report the first save. Both timed runs allowed three seconds after the initial request before the first edit. The watcher settings stayed the same.

### How many other models would that work on?

The scan looked under `app/models` for files with at least one `def` in a class that inherits directly from `ApplicationRecord` or `ActiveRecord::Base`. Each column counts the files that passed the source checks as Incrementally added support for [model declarations](../INTERNALS.md#what-about-active-record) and more kinds of edits.

| App | Files checked | Before model declarations | With model declarations | With heredocs and frozen arrays | Now |
|---|---:|---:|---:|---:|---:|
| Maybe | 44 | 0 | 6 | 6 | 7 |
| Mastodon | 89 | 0 | 11 | 11 | 12 |
| Gumroad | 166 | 2 | 19 | 19 | 27 |
| Discourse | 183 | 3 | 39 | 54 | 68 |
| GitLab | 365 | 0 | 22 | 25 | 26 |
| Total | 847 | 5 | 97 | 115 | 140 |

The scan used a plain subclass of `ActiveRecord::Base`. It didn't load and edit every model. Your app might override `validates`. A gem might have redefined the method you're editing. Incrementally checks those things when you save the file.

All 18 files that qualified in the previous round had heredocs. A separate check edited each of the 38 heredocs in memory, found the method containing the edit and compiled it.

In GitLab alone, `include` ruled out 143 files. A module can [hang on to a copy of the old method](../LIMITATIONS.md).

### Which of those extra 25 models got faster?

In Discourse there's a method that turns `"  Sushi "` into `"sushi"`. Editing it used to trigger a full reload because of a validation on the length of the group name. Incrementally could handle `maximum: 20`. It couldn't handle `maximum: MAX_GROUP_LENGTH`.

`MAX_GROUP_LENGTH = 20` is right there at the top of the class.

That can stay now. Same goes for the `after_save` block further down the file. In Maybe and Mastodon the sticking point was a lambda in an association. In GitLab it was a `default_scope`.

The benchmark picked one newly eligible model per app and made 69 edits to the same method with Rails and another 69 with Incrementally. Same temporary endpoint as above. All 69 pairs of requests counted toward the checks. The timings cover the last 66.

| Method | Reloader | Request after saving | Request p95 | Next request | Save to response |
|---|---|---:|---:|---:|---:|
| Maybe `Session#get_preferred_tab` | Rails | 89.80 | 112.54 | 17.99 | 89.80 |
|  | Incrementally | 19.76 | 31.05 | 17.72 | 19.76 |
| Mastodon `Collection#remote?` | Rails | 193.61 | 232.98 | 23.23 | 193.61 |
|  | Incrementally | 28.72 | 32.15 | 24.30 | 28.73 |
| Gumroad `SellerPlanOffer#active?` | Rails | 375.94 | 498.19 | 24.35 | 375.94 |
|  | Incrementally | 32.22 | 40.16 | 30.67 | 32.22 |
| Discourse `CustomEmoji.normalize_group` | Rails | 622.10 | 823.77 | 3.92 | 798.42 |
|  | Incrementally | 95.39 | 102.10 | 5.49 | 316.32 |
| GitLab `RepositoryLanguage#resolved_programming_language` | Rails | 3965.37 | 6050.28 | 16.13 | 4183.34 |
|  | Incrementally | 150.93 | 171.33 | 6.27 | 412.45 |

Where do the GitLab numbers in the README come from? Add up the time from save to response for all 69 edits, including the first three. That's 288.62 seconds with Rails and 27.19 seconds with Incrementally. The requests without an edit don't count toward that total.

GitLab didn't start out taking four seconds. The median request took 2.56 seconds for the first 11 timed edits and 5.74 seconds for the last 11. With Incrementally it went from 152ms to 151ms. It's unclear why the full reloads got slower. In Gumroad, adding the gem cost an extra 6ms on the request without an edit.

All 345 edits patched in place. All 1,420 responses checked out, including the requests after adding a validation, removing it and editing the method again. The ten full reloads with Incrementally came from the ten changes to validations.

Same revisions and [GitLab setup](#why-a-404) as before. None of the model files needed changes to qualify. These five methods made the list because they passed the new checks. In GitLab that still only covered 26 out of 365 models.

### Spree, Chatwoot and Canvas LMS

Turns out Spree really does have a `ShippingCalculator`. Its `available?` method got 69 edits with each reloader. Same deal with the methods in Chatwoot and Canvas LMS. All three apps used Rails' polling watcher and the same `GET /model_probe` action. The timings cover the last 66 pairs of requests.

| Method | Reloader | Request after saving | Request p95 | Next request | Save to response |
|---|---|---:|---:|---:|---:|
| Canvas LMS `CourseScoreStatistic#grades_presenter_hash` | Rails | 993.63 | 1498.11 | 69.85 | 993.63 |
|  | Incrementally | 945.96 | 1676.65 | 62.78 | 945.96 |
| Chatwoot `DataExportBatch#group_ids` | Rails | 239.04 | 288.95 | 33.21 | 239.04 |
|  | Incrementally | 41.36 | 51.66 | 31.40 | 41.36 |
| Spree `Spree::ShippingCalculator#available?` | Rails | 150.51 | 166.39 | 14.88 | 150.51 |
|  | Incrementally | 17.81 | 46.64 | 15.54 | 17.81 |

All 69 edits in Spree and all 69 in Chatwoot patched in place. Adding a validation and removing it each triggered a full reload. The next method edit patched in place. The benchmark checked all 852 responses across the three apps, the validator count, class identity and how many times Rails ran `to_prepare`.

A small Rails 8.1.4.1 app mounted Spree's engine (`31135f4c8`) with Ruby 3.4.13 and the database schema from Spree Starter (`4df1ff81c`). The action called `available?` directly, without loading a storefront or going through checkout. In Chatwoot (`d372548ec`, Ruby 3.4.13, Rails 8.0.5.2) the action called `group_ids` on the first page of a batch, where it can return the conversation IDs without a query.

### What happened in Canvas LMS?

The very first line inside `CourseScoreStatistic` says `belongs_to :course`. Canvas has its own implementation of `belongs_to`, so all 69 edits to `grades_presenter_hash` went back to Rails for a full reload. The answers checked out every time. Add up the waits across all 69 saves and you get 69.58 seconds with Rails and 69.32 with Incrementally.

How about a class that doesn't declare any associations or validations? Here's the whole thing.

```ruby
class TeacherEnrollment < Enrollment
  def teacher?
    true
  end
end
```

Rails picked up the edit and returned a 200. With Incrementally the very first edit produced this.

```text
[Incrementally] Patched TeacherEnrollment#teacher? (app/models/teacher_enrollment.rb) in 0.53ms
RuntimeError (Cannot register permissions after the application has been fully initialized)
```

Canvas registers permissions in `to_prepare` and freezes the registry after initialization. The patch ran `to_prepare` again with the frozen registry still in memory. The request returned a 500.

How often does Canvas need to register permissions when you edit `teacher?`?

The next run [left that one initializer to Rails](../README.md#what-if-a-to_prepare-block-needs-a-fresh-class). It covered 69 edits to `teacher?` with each reloader. The last 66 count toward the timings. This is the Canvas run in the README.

| Reloader | Request after saving | Request p95 | Next request | Save to response |
|---|---:|---:|---:|---:|
| Rails | 1023.19 | 1597.32 | 67.67 | 1023.19 |
| Incrementally | 49.36 | 53.78 | 40.31 | 49.36 |

All 69 edits patched in place. The benchmark checked all 284 responses and compared the registry with all 160 entries in `BASE_PERMISSIONS` after each request. Adding a validation and taking it back out each triggered a full reload with a fresh registry. The next method edit patched in place.

One difference worth mentioning. The registry stayed frozen through all 69 patches. After a full reload the same permissions came back in an unfrozen hash, both with stock Rails and with Incrementally. Canvas freezes it in `after_initialize`, which only runs at boot.

Canvas LMS was at `1c9f0bb80` with Ruby 3.4.4 and Rails 8.0.5.

## Mastodon, Gumroad and GitLab

Switching from Rails to Incrementally took a `require 'incrementally'` before the app initialized. The gem loaded from a local checkout and its Railtie installed the code reloader. The paths and watcher timings kept their defaults. No integrations were enabled.

GitLab got a domain and a token with no matching order. `AcmeChallengesController#show` looks for that order and, if it can't find one, calls `head :not_found`.

How do you know your change worked if you get an empty 404 either way? Have `show` set a response header and change its value every time you save the file. The benchmark checked the header, the empty body and the 404 on every request to `GET /-/acme-challenge`.

Gumroad's `LlmsController#index` got the same header trick, with a check that all 2,308 bytes of `GET /llms.txt` stayed the same. In Mastodon the edit just changed the `OK` that `HealthController#show` gives you when you hit `GET /health`.

| App | Reloader | Request after saving | Request p95 | Next request without an edit | Save to response |
|---|---|---:|---:|---:|---:|
| Mastodon | Rails | 182.47 | 203.79 | 26.16 | 182.47 |
| Mastodon | Incrementally | 34.25 | 39.23 | 31.02 | 34.25 |
| Gumroad | Rails | 334.43 | 421.56 | 27.49 | 334.43 |
| Gumroad | Incrementally | 31.71 | 36.65 | 30.32 | 31.71 |
| GitLab | Rails | 2797.77 | 3132.82 | 17.54 | 3083.97 |
| GitLab | Incrementally | 158.80 | 189.62 | 7.95 | 349.50 |

Mastodon and Gumroad checked for changes during the request. Both got a little slower on the next request without an edit.

GitLab uses the evented watcher. With Incrementally the wait for the watcher to report the save (187.84ms) took longer than the wait for GitLab to return the 404 (158.80ms). The total has its own timer, which is why adding those two medians won't get you exactly 349.50ms.

Incrementally patched all 69 edits without unloading the controllers. A `to_prepare` callback counted one call per edit and zero on the next request. Adding a constant to each controller and removing it triggered a full reload both times. The next method edit patched in place.

Those checks cover what came back in the response. If one of your [prepare callbacks](../INTERNALS.md#what-about-to_prepare) added the same thing to an array on the controller 23 times, you could get a perfectly good 404 every time.

### Why a 404?

The first attempt used `GET /-/liveness` and an edit to `Gitlab::HealthChecks::Probes::Collection#status`. Another method in the same file has a method-level `rescue`. At the time that was enough for Incrementally to hand the whole thing back to Rails for a full reload. Incrementally has since added support for method-level `rescue`.

The request returned a 500. Taking Incrementally out got the same 500. GitLab's `GitlabSchemasValidateConnection` query analyzer couldn't find `QueryAnalyzerHelpers` after the reload. **Both GitLab runs** had that one analyzer disabled, used a controller that could patch and shared one database between GitLab's main and CI connections.

| App | Revision | Ruby used | Ruby the app pins | Rails | Prepare callbacks before the benchmark added one |
|---|---|---|---|---|---:|
| Mastodon | `6e98c313` | 4.0.7 | 4.0.10 | 8.1.4.1 | 11 |
| Gumroad | `c965e5d5` | 3.4.13 | 3.4.12 | 8.1.4.1 | 5 |
| GitLab | `76ad39f8` | 3.4.13 | 3.4.13 | 8.0.5.2 | 14 |

## What did `to_prepare` cost?

The edits changed the return value of `EmojisController#search_aliases` in Discourse and `ApiRateLimiter#rate_limit` in Maybe. Each app ran with stock Rails, the previous version of Incrementally and the version that runs the prepare callbacks. The previous version is here for comparison. The current gem can [leave specific initializers to Rails](../README.md#what-if-a-to_prepare-block-needs-a-fresh-class).

| Discourse | Request after saving | Next request without an edit | Save to response |
|---|---:|---:|---:|
| Rails | 622.38 | 7.84 | 779.31 |
| Incrementally before `to_prepare` | 7.57 | 5.52 | 123.23 |
| Incrementally | 94.78 | 5.90 | 300.00 |
| Incrementally with [10ms watcher settings](../README.md#how-often-does-it-check-for-changes) | 92.09 | 6.94 | 126.47 |

Discourse had 598 prepare callbacks registered. Editing one method ran the whole callback chain. That added about 87ms to the request. The watcher also took longer to report the change in that run. You can see the difference between the last two rows even though both ran the same callbacks.

| Maybe | Request after saving | Next request without an edit |
|---|---:|---:|
| Rails | 214.35 | 90.14 |
| Incrementally before `to_prepare` | 92.42 | 86.74 |
| Incrementally | 92.49 | 91.93 |

Maybe had three. Seven hundredths of a millisecond is a pretty small difference. Rails was polling, so the request could start as soon as the file hit disk.

One extra callback counted how often Rails ran it. Once on all 23 edits in each app with the new version, zero times on the following requests. The benchmark checked the edited value in every response, the other 1,894 emoji aliases in Discourse and the quota, counter and response header in Maybe. None of the patches unloaded the class.

Discourse ran at `ba12bbda` with Ruby 4.0.7 and Rails 8.1.4.1. Maybe ran at `77b54698` with Ruby 3.4.4 and Rails 7.2.2.1.

## Before patches ran the prepare callbacks

The rest of the numbers on this page are from earlier versions of the gem.

### Discourse

In Discourse, the edit to `EmojisController#search_aliases` added a key to the response from `GET /emojis/search-aliases.json`. Its value identified which version of the code ran. Each request included a check on that value and a digest of the other 1,894 aliases.

### How long did the request take?

| What changed | Rails | Incrementally | Incrementally, 10ms settings |
|---|---:|---:|---:|
| Changed a method body | 884.52 | 9.95 | 7.90 |
| Changed a keyword argument and its default | 878.76 | 9.47 | 8.21 |
| Added a private method and called it | 833.72 | 11.91 | 8.43 |
| Added a class in a new file and called it | 642.12 | 10.85 | 8.44 |
| Changed a constant | 601.59 | 614.23 | 587.11 |

### How long from save to response?

| What changed | Rails | Incrementally | Incrementally, 10ms settings |
|---|---:|---:|---:|
| Changed a method body | 1061.73 | 126.01 | 41.01 |
| Changed a keyword argument and its default | 1023.98 | 123.64 | 41.30 |
| Added a private method and called it | 998.49 | 126.35 | 41.61 |
| Added a class in a new file and called it | 824.46 | 131.62 | 49.90 |
| Changed a constant | 777.39 | 784.48 | 619.36 |

The last column in both tables uses [10ms for latency and 10ms for debounce](../README.md#how-often-does-it-check-for-changes). Discourse uses the evented watcher. Both configurations of Incrementally patched all 92 edits across the first four rows without unloading the controller. Changing the constant caused a full reload all 23 times in each run. The next method edit patched in place.

### Did it really take 885ms to reload?

That time it did. The machine was busy, so the method body benchmark got another run, this time starting with Incrementally. This run predates the prepare callbacks.

| Reloader | Request after saving | Next request without an edit | Save to response |
|---|---:|---:|---:|
| Rails | 667.36 | 8.86 | 786.63 |
| Incrementally | 8.31 | 5.79 | 115.43 |
| Incrementally, 10ms settings | 11.23 | 8.42 | 35.47 |

### Can you beat the file watcher?

The new class test added a file in `app/models` and changed the controller to call it. With the 10ms settings, the watcher delivered those files in separate notifications all 23 times. An earlier trial with the 10ms settings made the request as soon as the watcher reported a change and got the previous value back. For the tables above, the script waited for the watcher to report both files. The second table includes that wait.

Stock Rails also returned stale responses after several quick saves of different code of the same length, even though Rails unloaded the class. The tables exclude those runs. The new runs used edits of varying sizes.

Discourse was at `ba12bbda`, with Ruby 4.0.7 and Rails 8.1.4.1.

### Maybe

### What happened to the sign-in page?

In Maybe, changing `DS::Button#merged_opts` added a data attribute to the submit button on `GET /sessions/new`. The benchmark checked the attribute, the title and the form fields. Rails was polling. Lookbook had its own evented watcher, so all three runs waited for it to see the edit.

| Reloader | Request | Save to response | Edits patched | Previews refreshed |
|---|---:|---:|---:|---:|
| Rails | 152.46 | 283.90 | 0/23 | 23/23 |
| Incrementally | 164.85 | 291.62 | 0/23 | 23/23 |
| Incrementally with [the Lookbook integration](../README.md#using-lookbook) | 88.00 | 240.49 | 23/23 | 23/23 |

Lookbook wanted a reload every time the button changed. Without the integration you paid for Incrementally to check what changed and still had to wait for Rails to reload the app. With the integration Incrementally replaced the method and Lookbook refreshed the previews.

### What if you edit something Lookbook doesn't care about?

The edit changed `ApiRateLimiter#rate_limit`. Local test accounts made authenticated requests to `GET /api/v1/usage`. Rails checked for changes on each request, so the request could start as soon as the file hit disk. The median went from **187.27ms** with Rails to **77.91ms** with Incrementally. All 23 edits patched without the Lookbook integration. The checks covered the limit in both the response body and the header, the request counter, the remaining quota and the tier.

Maybe was at `77b54698`, with Ruby 3.4.4, Rails 7.2.2.1 and Lookbook 2.3.11.

## Earlier runs

The first two rounds used older versions of Incrementally. Paths required manual configuration, the Lookbook integration was built in and changing method arguments caused a full reload.

<details>
<summary>How the benchmarks changed</summary>

### Discourse

In Discourse there's an endpoint that gives you the search aliases for emojis. The benchmark added one more key to the response in `EmojisController#search_aliases`, changed its value on every edit and checked that the other 1,894 aliases stayed the same.

Here's what happened on `GET /emojis/search-aliases.json` in the second round. All times are in milliseconds.

| Reloader | First request after an edit, p50 | p95 | Next request without an edit, p50 | Save through response, p50 | Edits patched |
|---|---:|---:|---:|---:|---:|
| Rails | 586.97 | 664.39 | 7.17 | 761.81 | 0/23 |
| Incrementally, scanning for changes | 46.94 | 48.33 | 6.54 | 165.32 | 23/23 |
| Incrementally, using the filenames from the watcher | 7.95 | 8.92 | 5.40 | 126.28 | 23/23 |

#### Why scan for changes?

Rails' evented file watcher already knew which files had changed. Incrementally used that information to determine that *something* changed, then went through all the files to figure out which ones.

That's 23 scans for 23 edits. Once Incrementally started hanging on to the filenames, it took zero snapshots in 50 requests (including the two that did a full reload).

#### So it took 8ms to see the change?

It took 8ms to serve the request. The benchmark waited for the watcher to report the edit *before* making that request. The median wait alone was 118.09ms. If you're interested in the time from saving the file to getting a response, that's the 126.28ms number.

The status, the extra key and a digest of the original aliases matched across all 50 requests in each run. The controller stayed loaded through all 23 method edits with Incrementally. Changing the signature of `search_aliases` caused a full reload, as did changing it back. The next edit to the body patched just fine.

This was Discourse `ba12bbda`, Ruby 4.0.7, Rails 8.1.4.1 and Prism 1.9.0. The benchmark used Bundler 4.0.20 with Discourse's lockfile and added `app/controllers` to Incrementally's paths.

### Maybe

#### Why add a Lookbook integration?

In Maybe, changing `DS::Button#merged_opts` added a data attribute to the submit button on `GET /sessions/new`. On the first run Rails reloaded the app on every single edit. All 12 of them.

Lookbook was watching the same file.

Even when the only change was a new definition of `merged_opts`, Lookbook still needed to refresh the previews. The integration lets it do that. Here's the second round, with the same 350ms allowance for Lookbook to pick up each edit *before* the request timer started.

| Reloader | First request after an edit, p50 (ms) | p95 (ms) | Next request without an edit, p50 (ms) | Edits patched | Preview parses |
|---|---:|---:|---:|---:|---:|
| Rails | 165.83 | 198.18 | 79.94 | 0/12 | 12 |
| Incrementally | 177.36 | 192.87 | 82.40 | 0/12 | 12 |
| Incrementally with the Lookbook integration | 111.93 | 119.55 | 85.89 | 12/12 | 12 |

The button class stayed loaded with the integration. The response status, title, form fields and button attribute agreed across all 28 requests in each run. Changing just the template and changing the template and Ruby file together both caused a full reload and a preview parse. The next Ruby method edit patched in place.

One thing worth mentioning if you try this yourself. An earlier run used a bunch of changes in quick succession, all the same length. Once, stock Rails returned the value from the previous edit. The timed runs varied the length of the value and checked it on every response.

Maybe was at `77b54698`, using Ruby 3.4.4, Rails 7.2.2.1, Prism 1.4.0 and Lookbook 2.3.11. Rails was polling and Lookbook was using its evented watcher. Incrementally's paths included `app/components`.

#### What about a request that doesn't render anything from Lookbook?

An edit to `ApiRateLimiter#rate_limit` went through `GET /api/v1/usage` with local test accounts and encrypted API keys. The response body, rate limit header, counter, remaining quota and tier matched across all 50 pairs of requests. The class stayed loaded until a change to the tier table triggered a full reload. The next method edit patched in place.

This test only ran in the first round.

### The first round

These are the original request times, in milliseconds. The second round included a fresh Rails comparison, which is why you'll see two slightly different sets of numbers for Rails itself.

| Request | Samples per run | Rails p50 | Incrementally p50 | Rails p95 | Incrementally p95 | Edits patched |
|---|---:|---:|---:|---:|---:|---:|
| Maybe API usage | 20 | 181.49 | 76.06 | 196.63 | 84.91 | 23/23 |
| Discourse emoji aliases | 20 | 584.18 | 53.44 | 668.57 | 59.50 | 23/23 |
| Maybe sign-in page | 10 | 161.62 | 171.43 | 359.82 | 310.08 | 0/12 |

Including the wait for the file watcher, the median time from save through response on Discourse was 755.96ms with Rails and 170.86ms with Incrementally in this run.

### What counted?

Each run had its own development process, a temporary PostgreSQL database and an isolated Redis process. The clock started when the request entered the Rack app and stopped when the response came back. Boot time isn't included.

Each edit got two requests. One right away and another without touching anything. The timings exclude the first three pairs for the JSON endpoints and the first two for the sign-in page. Those edits still counted toward the checks. That's why the table shows 23 edits and 20 timing samples.

There's also an initial request, a change to the structure of the class, a change back and one last method edit to see if patching still works after a reload. That's 50 requests for each JSON endpoint and 28 for the sign-in page.

The checks covered the response fields described above, class identity, unloads and patch notifications. Two identical responses can still have very different side effects. If you're curious about your app, try the page you're actually waiting on.

</details>
