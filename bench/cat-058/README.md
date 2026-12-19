# CAT-058: exception message matching

Classifying an exception by searching `ex.message` allocates the message
string and scans it on every check. A typed rescue or `is_a?` check asks the
type directly and cannot drift when a dependency rewords its message.

## Before / After

```crystal
def timeout?(ex : Exception)
  msg = ex.message
  msg.nil? ? false : msg.includes?("timed out") || msg.includes?("timeout")
end
```

```crystal
class TimeoutError < Exception
end

def timeout?(ex : Exception)
  ex.is_a?(TimeoutError)
end
```

## Results (macOS ARM, Crystal 1.22.3)

```
n=1000    message=0.0002  s  typed=0.0     s  message is 254.35x slower
n=10000   message=0.0018  s  typed=0.0     s  message is 200.74x slower
n=100000  message=0.0179  s  typed=0.0001  s  message is 195.4x slower
```

## Run

`crystal run bench/cat-058/bench_exception_message_match.cr`

The benchmark isolates the message search from the exception raising so the
cost of the string match is visible; real code also pays for allocation and
backtraces.
