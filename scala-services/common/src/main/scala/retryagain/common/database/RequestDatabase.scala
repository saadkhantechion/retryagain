package retryagain.common.database

import cats.effect.IO
import javax.sql.DataSource
import scalikejdbc.*

final class RequestDatabase(source: DataSource):
  private def run[A](mode: Option[SQLSyntax])(operation: DBSession => A): IO[A] =
    IO.blocking {
      DB(source.getConnection).localTx { implicit session =>
        mode.foreach { statement =>
          sql"$statement".execute.apply(); ()
        }
        sql"set local search_path to retryagain, pg_temp".execute.apply()
        operation(session)
      }
    }
  def localTx[A](operation: DBSession => A): IO[A]  = run(None)(operation)
  def readOnly[A](operation: DBSession => A): IO[A] = run(Some(sqls"set transaction read only"))(operation)
  def snapshot[A](operation: DBSession => A): IO[A] =
    run(Some(sqls"set transaction isolation level repeatable read, read only"))(operation)

trait DatabaseBindings:
  lazy val dataSource: DataSource
  lazy val database = new RequestDatabase(dataSource)
