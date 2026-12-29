require "spin_dle"

puts "version=#{SpinDle::VERSION}"
puts "init_count=#{SpinDle.init_count}"
puts "ascii=#{SpinDle.label("ruby")}"
puts "trimmed=#{SpinDle.label("  spinel  ")}"
puts "unicode=#{SpinDle.label("ルビー ruby")}"
puts "tags=#{SpinDle.join_tags(["ruby", "", "  ", "ルビー", nil, "native"])}"
puts "empty_tags=#{SpinDle.join_tags([])}"

begin
  SpinDle.label("   ")
  puts "blank_error=missed"
rescue ArgumentError => e
  puts "blank_error=#{e.message}"
end

begin
  SpinDle.label(nil)
  puts "nil_error=missed"
rescue ArgumentError => e
  puts "nil_error=#{e.message}"
end
