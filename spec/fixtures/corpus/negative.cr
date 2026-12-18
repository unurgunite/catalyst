def clean(values)
  values.min
end

def cat005_cli_args
  while arg = ARGV.shift
    puts arg
  end
end

class StoredSocket
  def initialize
    socket = TCPSocket.new("host", 80)
    @socket = socket
  end
end
