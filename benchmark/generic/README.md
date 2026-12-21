# Why not just check what changed?

Change the price from 10 to 250 with the generic version and you can get both prices back in the same request.

Run `bundle exec ruby benchmark/generic/check.rb` from the root of this repo.

| Where the second price came from | Incrementally | Generic | Rails only |
|---|---|---|---|
| Asked the object for its price | Reload | 250, 250 | Reload |
| Called a copy of the method saved earlier | Reload | 250, 10 | Reload |

Have a look at [the two modules](check.rb). Neither one does anything when you extend the class. Both wait until you ask for the price. By the time you save the file, one of them has a copy of the old method.

## How do the two experiments work?

The [generic version](source.rb) leaves unfamiliar class declarations alone if everything between the method definitions is byte for byte identical. The method names and their order have to match too. You can change a method body or its arguments. Add a method to one of these files and Rails reloads the app.

The checks on constants, class state, aliases, method owners and source locations still apply. Changing a method that calculated a constant would still get a reload. The example above got past all those checks.

The second version makes exceptions only for calls defined in Rails with literal arguments and no block. Declarations the gem already recognizes still go through the usual checks.

Both experiments live here. Neither ships in the gem.

## How many more models qualified?

Both experiments used [the same model files and app revisions](../real-apps.md#how-many-other-models-would-that-work-on). These results predate support for scoped associations, callback blocks and constants in validations. Run `bundle exec ruby benchmark/generic/coverage.rb path/to/app` with one or more app directories to compare both experiments against the current gem.

| App | Files checked | Incrementally | Generic | Rails only |
|---|---:|---:|---:|---:|
| Maybe | 44 | 6 | 16 | 6 |
| Mastodon | 89 | 11 | 38 | 11 |
| Gumroad | 166 | 19 | 79 | 23 |
| Discourse | 183 | 54 | 89 | 54 |
| GitLab | 365 | 25 | 90 | 26 |
| Total | 847 | 115 | 312 | 120 |

The scan uses a plain subclass of Active Record. In Maybe, for instance, `has_one_attached` works once the app has loaded Active Storage. The scan missed that one.

## What happened on the next request?

All five methods below used to trigger a full reload. Each app ran with stock Rails, Incrementally and both experiments. The benchmark changed the return value, made the request twice, added a validation, took it back out and changed the method again.

| Method | Generic | Rails only |
|---|---|---|
| Maybe `FamilyExport#filename` | Patched | Patched |
| Mastodon `Appeal#pending?` | Patched | Reloaded |
| Gumroad `Follower#confirmed?` | Patched | Reloaded |
| Discourse `CustomEmoji.normalize_group` | Patched | Reloaded |
| GitLab `MergeRequestContextCommitDiffFile#path` | Patched | Reloaded |

Stock Rails and the generic version each got three rounds of method edits. The others got one apiece. All 160 responses from the temporary endpoints agreed with Rails. The benchmark also checked the validator count, class identity, patch and fallback notifications and prepare callbacks. Adding and removing the validation always triggered a full reload.

The generic version failed 20 of 196 specs. Nineteen expected a declaration to trigger a full reload. The twentieth was the one where you got two different prices. The gem and the narrower experiment passed all 196.
