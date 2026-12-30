package retryagain.archive

trait ArchiveRegistry:
  lazy val archiveBatchRepository: ArchiveBatchRepository
  lazy val worker: ArchiveWorker
