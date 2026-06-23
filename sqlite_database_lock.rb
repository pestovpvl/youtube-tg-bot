class SQLiteDatabaseLock
  @locks = {}
  @locks_mutex = Mutex.new

  def self.for(path)
    key = File.expand_path(path.to_s)
    @locks_mutex.synchronize do
      @locks[key] ||= Mutex.new
    end
  end
end
