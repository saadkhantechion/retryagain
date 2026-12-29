package retryagain.bulk

import retryagain.common.bulk.{BulkWorkRepository, BulkWorkRepositoryDefault}
import retryagain.common.database.DatabaseBindings
import retryagain.messaging.{IngressTopics, IngressWriter}

trait BulkRetryRegistryDefault extends BulkRetryRegistry with DatabaseBindings:
  self =>
  lazy val topic: String
  lazy val dlq: String
  lazy val ingress: IngressTopics
  lazy val writer: IngressWriter
  override lazy val repository: BulkWorkRepository = new BulkWorkRepositoryDefault:
    override lazy val database = self.database
  override lazy val worker: BulkWorker = new BulkWorkerDefault:
    override lazy val repository = self.repository
    override lazy val topic      = self.topic
    override lazy val dlq        = self.dlq
    override lazy val ingress    = self.ingress
    override lazy val writer     = self.writer
