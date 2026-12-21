# Why not just check what changed?

Change `Quote#price` from 10 to 250. `Quote.new.price` gives you 250. `Quote.published` gives you 10. Same request.

Run `bundle exec ruby benchmark/generic/check.rb` from the root of this repo.

| Where the second price came from | Incrementally | Generic | Rails only |
|---|---|---|---|
| Asked the object for its price | Reload | 250, 250 | Reload |
| Called a copy of the method saved earlier | Reload | 250, 10 | Reload |

Both [modules](check.rb) wait until you call `published` to look up the price. `CurrentPrice` asks a new `Quote` every time. `SavedPrice` saves `instance_method(:price)` the first time around. Guess which one still thinks it's 10.

## What if the rest of the file didn't change?

The [generic version](source.rb) lets you edit a method's body or arguments as long as the names and order of the methods match and everything in between is byte for byte identical. Add a method and Rails takes over.

The checks on constants, class state, aliases, method owners and source locations still apply. Editing a method that calculated a constant would get a reload. The price change passed every one of those checks.

`Rails only` gives unfamiliar declarations a pass if Rails defined them and you supplied literal arguments and no block. Declarations the gem recognizes get the usual checks. Both experiments live here. Neither ships in the gem.

## How many more models qualified?

Same [files and revisions](../real-apps.md#how-many-other-models-would-that-work-on), before the gem supported scoped associations, callback blocks and constants in validations.

| App | Files checked | Incrementally | Generic | Rails only |
|---|---:|---:|---:|---:|
| Maybe | 44 | 6 | 16 | 6 |
| Mastodon | 89 | 11 | 38 | 11 |
| Gumroad | 166 | 19 | 79 | 23 |
| Discourse | 183 | 54 | 89 | 54 |
| GitLab | 365 | 25 | 90 | 26 |
| Total | 847 | 115 | 312 | 120 |

The scan uses a plain subclass of Active Record. It missed `has_one_attached` in Maybe, for instance. That one works once the app loads Active Storage.

To compare both experiments with the gem as it stands today, run `bundle exec ruby benchmark/generic/coverage.rb path/to/app` with one or more app directories.

## What happened on the next request?

All five methods used to get a full reload. Each app got the same edits with stock Rails, Incrementally and both experiments. Change the return value, make two requests, add a validation, remove it and edit the method again.

| Method | Generic | Rails only |
|---|---|---|
| Maybe `FamilyExport#filename` | Patched | Patched |
| Mastodon `Appeal#pending?` | Patched | Reloaded |
| Gumroad `Follower#confirmed?` | Patched | Reloaded |
| Discourse `CustomEmoji.normalize_group` | Patched | Reloaded |
| GitLab `MergeRequestContextCommitDiffFile#path` | Patched | Reloaded |

Stock Rails and the generic version got three rounds of method edits apiece. The others got one. All 160 responses agreed with Rails. The benchmark also checked validator counts, class identity, patch and fallback notifications and prepare callbacks. Adding and removing the validation always triggered a full reload.

The generic version failed 20 of 196 specs. Nineteen expected a declaration to trigger a full reload. The twentieth was the one where you got two different prices. The gem and the narrower experiment passed all 196.
