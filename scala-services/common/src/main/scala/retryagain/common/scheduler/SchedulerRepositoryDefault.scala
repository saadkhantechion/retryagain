package retryagain.common.scheduler

import retryagain.common.database.RequestDatabase

import cats.effect.IO
import retryagain.smithy.api.policy.PolicyNotFound
import retryagain.smithy.api.receiver.ScopeName
import retryagain.smithy.api.scheduler.*
import scalikejdbc.*

import java.util.UUID

trait SchedulerRepositoryDefault extends SchedulerRepository:
  lazy val database: RequestDatabase

  private def read(filter: SQLSyntax)(using DBSession): List[SchedulerResult] =
    sql"""select s.id, s.name, s.running, p.service, p.grp from schedulers s
          left join policies p on s.id=p.scheduler_id $filter
          order by s.name, s.id, p.service, p.grp"""
      .one(row => (UUID.fromString(row.string("id")), row.string("name"), row.boolean("running")))
      .toMany(row =>
        row.stringOpt("service").map(service => PolicyReference(ScopeName(service), ScopeName(row.string("grp"))))
      )
      .map((key, policies) => SchedulerResult(key._1, key._2, key._3, policies.toList))
      .list
      .apply()

  private def byId(id: UUID)(using DBSession): Option[SchedulerResult] =
    read(sqls"where s.id=cast(${id.toString} as uuid)").headOption

  def create(name: String): IO[SchedulerResult] = database.localTx { implicit session =>
    sql"insert into schedulers(name) values ($name) returning id"
      .map(row => SchedulerResult(UUID.fromString(row.string("id")), name, false, Nil))
      .single
      .apply()
      .get
  }

  def find(id: UUID): IO[Option[SchedulerResult]] = database.readOnly(implicit session => byId(id))

  def list(): IO[List[SchedulerResult]] = database.readOnly(implicit session => read(sqls""))

  def update(id: UUID, name: String): IO[Option[SchedulerResult]] = database.localTx { implicit session =>
    val changed = sql"update schedulers set name=$name where id=cast(${id.toString} as uuid)".update.apply()
    if changed == 0 then None else byId(id)
  }

  def delete(id: UUID): IO[Boolean] = database.localTx { implicit session =>
    sql"delete from schedulers where id=cast(${id.toString} as uuid)".update.apply() == 1
  }

  def setPolicies(id: UUID, policies: List[PolicyReference]): IO[SchedulerResult] = database.localTx {
    implicit session =>
      val uuid   = sqls"cast(${id.toString} as uuid)"
      val exists = sql"select id from schedulers where id=$uuid for update".map(_.string(1)).single.apply()
      if exists.isEmpty then throw SchedulerNotFound()
      // Lock requested policies in a consistent order before changing any membership.
      val wanted =
        policies.map(p => sqls"(service=${p.transactionServiceName.value} and grp=${p.transactionGroupName.value})")
      if wanted.nonEmpty then
        val filter = wanted.reduceLeft((a, b) => sqls"$a or $b")
        val owners = sql"select scheduler_id from policies where $filter order by policy_id for update"
          .map(_.stringOpt(1))
          .list
          .apply()
        if owners.size != policies.size then throw PolicyNotFound()
        if owners.flatten.exists(_ != id.toString) then throw SchedulerConflict()
        sql"update policies set scheduler_id=null where scheduler_id=$uuid and not ($filter)".update.apply()
        sql"update policies set scheduler_id=$uuid where scheduler_id is null and ($filter)".update.apply()
      else sql"update policies set scheduler_id=null where scheduler_id=$uuid".update.apply()
      byId(id).getOrElse(throw SchedulerNotFound())
  }

  def setRunning(id: UUID, running: Boolean): IO[Boolean] = database.localTx { implicit session =>
    sql"update schedulers set running=$running where id=cast(${id.toString} as uuid)".update.apply() == 1
  }
