package retryagain.migrator

trait DatabaseMigrator:
  def migrate(): Unit
