def cat001_sort_first(values)
  values.sort.first
end

def cat033_select_map(values)
  values.select { |value| value > 0 }.map { |value| value * 2 }
end

def cat038_capacity(values)
  result = Array(Int32).new
  values.each { |value| result << value }
  result
end
