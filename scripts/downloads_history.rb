#!/usr/bin/env ruby
require 'time'
require_relative '../downloads_repository'

def compact_time(value)
  return '-' if value.nil? || value.empty?

  Time.parse(value).utc.strftime('%Y-%m-%d %H:%M:%S')
rescue ArgumentError
  value
end

def truncate(value, max_length)
  text = value.to_s
  return text if text.length <= max_length

  "#{text[0, max_length - 3]}..."
end

raw_limit = ENV['LIMIT'].to_s.strip
limit = raw_limit.match?(/\A\d+\z/) ? raw_limit.to_i : 20
status = ENV['STATUS']

repo = DownloadsRepository.new
rows = repo.recent(limit: limit, status: status)

if rows.empty?
  puts 'No download history found.'
  exit 0
end

header = [
  ['job_id', 12],
  ['status', 10],
  ['chat_id', 12],
  ['user_id', 12],
  ['created_at', 20],
  ['finished_at', 20],
  ['source_url', 60]
]

puts header.map { |name, width| name.ljust(width) }.join(' ')
puts '-' * (header.sum(&:last) + (header.length - 1))

rows.each do |row|
  values = [
    [row['job_id'], 12],
    [row['status'], 10],
    [row['chat_id'].to_s, 12],
    [row['user_id'].to_s, 12],
    [compact_time(row['created_at']), 20],
    [compact_time(row['finished_at']), 20],
    [truncate(row['source_url'], 60), 60]
  ]

  puts values.map { |value, width| value.to_s.ljust(width) }.join(' ')

  next if row['error_message'].nil? || row['error_message'].empty?

  puts "  error: #{truncate(row['error_message'], 140)}"
end
