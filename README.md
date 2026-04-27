# Incrementally

Replace the methods that changed. Leave the rest of the class alone.

Add `gem 'incrementally', group: :development` to your Gemfile and restart Rails. Visit a page, change a method it calls and refresh.

Add a new method or a whole new class and try it again.

Change a constant or edit your routes and Rails reloads the app as usual. Rails runs `to_prepare` after a patch too. Watch out for classes that save the result of a method call.

Set `config.incrementally.paths` in development.rb to limit which directories get patched. Set it to `[]` to turn this off.

The development log shows which methods changed. Set `config.incrementally.log = false` to turn that off.

If you use `ActiveSupport::EventedFileUpdateChecker`, you can set `config.incrementally.latency` and `config.incrementally.debounce` in seconds.

Put `# incrementally: off` at the top of a file to have Rails reload the app whenever you change it.

## Benchmarks

Run `bin/rails incrementally:benchmark` in your app. It makes 69 edits by default. In a hurry? Try `bin/rails 'incrementally:benchmark[10]'`.
