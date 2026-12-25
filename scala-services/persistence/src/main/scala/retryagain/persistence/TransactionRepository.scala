package retryagain.persistence

import retryagain.domain.*

trait TransactionRepository:
  def receive(command: Submission): Either[Rejection, Receipt]
