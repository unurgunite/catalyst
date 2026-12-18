# CAT-053: nested retry amplification

Calling a method that retries from inside another retry loop multiplies the
attempt count: 5 outer attempts x 5 inner attempts = up to 25 calls, and a
third layer makes it 125. Keep retries in one layer and pass a deadline down.

## Before / After

```crystal
def get(url)
  5.times do
    begin
      fetch(url)
    rescue
      sleep 1.second
    end
  end
end
```

```crystal
def get(url)
  fetch(url, deadline: 3.seconds)
end
```

## Results (macOS ARM, Crystal 1.22.3)

```
n=10      nested=0.001733 s  single=0.000323 s  nested is 5.37x slower
n=100     nested=0.017619 s  single=0.003212 s  nested is 5.49x slower
n=1000    nested=0.174152 s  single=0.03247  s  nested is 5.36x slower
n=10000   nested=1.758396 s  single=0.322907 s  nested is 5.45x slower
n=100000  nested=17.38601 s  single=3.248848 s  nested is 5.35x slower
```

## Run

`crystal run bench/cat-053/bench_retry_amplification.cr`

The benchmark models attempt-loop overhead; real retries also pay for network
round trips, connection setup, and backoff sleeps.
