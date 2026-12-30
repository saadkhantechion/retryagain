package retryagain.archive

import retryagain.common.database.DatabaseBindings

trait ArchiveRegistryDefault extends ArchiveRegistry with DatabaseBindings:
  self =>
  override lazy val archiveBatchRepository: ArchiveBatchRepository = new ArchiveBatchRepositoryDefault:
    override lazy val database = self.database
  override lazy val worker: ArchiveWorker = new ArchiveWorkerDefault:
    override lazy val repository = self.archiveBatchRepository
