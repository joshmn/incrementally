# Incrementally

Can you change one method without reloading the whole file?

Apparently.

```ruby
before = File.read('quote.rb')
load 'quote.rb'
quote = Quote.new

# Save a change to Quote#amount.
Incrementally.update(Quote, before, File.read('quote.rb'), path: 'quote.rb')
quote.amount
```

It only works on a class with plain instance methods. There's no file watcher yet.
