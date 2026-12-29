package retryagain.common.alert

import retryagain.common.database.RequestDatabase

import cats.effect.IO
import retryagain.smithy.api.alert.*
import java.util.UUID
import retryagain.smithy.api.callback.CallbackEndpoint
import scalikejdbc.*
import smithy4s.{Blob, Schema}
import smithy4s.json.Json
import smithy4s.time.Timestamp
import java.time.Instant

trait AlertRepositoryDefault extends AlertRepository:
  lazy val database: RequestDatabase
  private def decode[A: Schema](value: String): A = Json.read[A](Blob(value)).fold(e => throw e, identity)
  private def rule(row: WrappedResultSet): AlertRule =
    def stamp(name: String) = row.timestampOpt(name).map(v => Timestamp.fromInstant(v.toInstant))
    AlertRule(
      UUID.fromString(row.string("id")),
      decode[AlertDefinition](row.string("definition")),
      row.longOpt("observed"),
      stamp("checked_at"),
      stamp("opened_at"),
      stamp("escalated_at")
    )
  private def event(row: WrappedResultSet): AlertEvent =
    AlertEvent(
      decode[AlertNotification](row.string("message")),
      UUID.fromString(row.string("destination_id")),
      row.string("status"),
      row.int("attempts")
    )
  private def cancel(id: UUID)(using DBSession): Unit =
    sql"""update alert_events set status='CANCELLED' where rule_id=cast(${id.toString} as uuid)
       and status in ('PENDING','SENDING')""".update.apply()
    ()

  def save(id: Option[UUID], definition: AlertDefinition): IO[Option[AlertRule]] = database.localTx {
    implicit session =>
      val json      = Json.writeBlob(definition).toUTF8String
      val primary   = definition.callbackId.toString
      val secondary = definition.escalationCallbackId.map(_.toString)
      id match
        case None =>
          sql"""insert into alert_rules(definition,callback_id,escalation_id)
          values(cast($json as jsonb),cast($primary as uuid),cast($secondary as uuid)) returning *"""
            .map(rule)
            .single
            .apply()
        case Some(key) =>
          sql"select * from alert_rules where id=cast(${key.toString} as uuid) for update"
            .map(rule)
            .single
            .apply()
            .flatMap { old =>
              if old.definition == definition then Some(old)
              else
                cancel(key)
                sql"""update alert_rules set definition=cast($json as jsonb),callback_id=cast($primary as uuid),escalation_id=cast($secondary as uuid),
              incident_id=null,opened_at=null,escalated_at=null,checked_at=null,observed=null
              where id=cast(${key.toString} as uuid) returning *""".map(rule).single.apply()
            }
  }
  def find(id: UUID): IO[Option[AlertRule]] = database.readOnly { implicit session =>
    sql"select * from alert_rules where id=cast(${id.toString} as uuid)".map(rule).single.apply()
  }
  def list(): IO[List[AlertRule]] = database.readOnly { implicit session =>
    sql"select * from alert_rules order by definition->>'name',id".map(rule).list.apply()
  }
  def history(): IO[List[AlertEvent]] = database.readOnly { implicit session =>
    sql"select message,destination_id,status,attempts from alert_events order by created_at desc,event_id limit 100"
      .map(event)
      .list
      .apply()
  }
  def delete(id: UUID): IO[Boolean] = database.localTx { implicit session =>
    val deleted = sql"delete from alert_rules where id=cast(${id.toString} as uuid)".update.apply()
    if deleted == 1 then cancel(id)
    deleted == 1
  }

  private def observe(d: AlertDefinition, now: Instant)(using DBSession): Long =
    val service = d.transactionServiceName.fold(sqls"true")(s => sqls"r.service=$s")
    val group   = d.transactionGroupName.fold(sqls"true")(g => sqls"r.grp=$g")
    val scope   = sqls"$service and $group"
    val query = d.metric match
      case AlertMetric.EXHAUSTED =>
        sql"""select count(*) from retry_management r where $scope and r.state='EXHAUSTED'"""
      case AlertMetric.UNRESOLVED_SECONDS =>
        sql"""select greatest(0,floor(extract(epoch from cast($now as timestamptz)-min(r.created_at))))::bigint
              from retry_management r where $scope and r.state<>'RESOLVED'"""
      case AlertMetric.OLDEST_DUE_LAG_SECONDS =>
        sql"""select greatest(0,floor(extract(epoch from cast($now as timestamptz)-min(r.due))))::bigint
             from retry_management r join policies p on p.policy_id=r.policy_id join schedulers s on s.id=p.scheduler_id
             where $scope and s.running and not p.paused and r.state='PENDING' and r.due<=$now
             and (r.expires_at is null or r.expires_at>$now)
             and (r.calendar_snapshot is null or retry_open_at($now,r.calendar_snapshot)=$now)"""
      case AlertMetric.CALLBACK_FAILURES_5M =>
        sql"""select count(*) from (select * from retry_attempts union all select * from archived_attempts) a
             join retry_management r using(retry_management_id)
             where $scope and a.outcome in ('FAILED','TIMEOUT','ABANDONED') and a.completed_at>${now.minusSeconds(
            300
          )} and a.completed_at<=$now"""
    query.map(_.long(1)).single.apply().getOrElse(0L)

  private def check(r: AlertRule, incident: Option[UUID], now: Instant)(using DBSession): Unit =
    val d     = r.definition
    val value = observe(d, now)
    val key   = r.id.toString
    def enqueue(kind: String, token: UUID, destination: UUID): Unit =
      val id = UUID.randomUUID()
      val msg = AlertNotification(
        id,
        token,
        r.id,
        d.name,
        d.metric,
        kind,
        d.threshold,
        value,
        Timestamp.fromInstant(now),
        d.transactionServiceName,
        d.transactionGroupName
      )
      val json = Json.writeBlob(msg).toUTF8String
      sql"""insert into alert_events(event_id,rule_id,incident_id,kind,destination_id,endpoint,message,created_at,available_at)
        select cast(${id.toString} as uuid),cast($key as uuid),cast(${token.toString} as uuid),$kind,id,endpoint,cast($json as jsonb),$now,$now
        from callbacks where id=cast(${destination.toString} as uuid)""".update.apply()
      ()
    val breached = value >= d.threshold
    val active   = if breached then Some(incident.getOrElse(UUID.randomUUID())) else None
    val opened   = active.map(_ => r.openedAt.map(_.toInstant).getOrElse(now))
    val escalate = for
      since  <- opened
      delay  <- d.escalationAfterSeconds
      target <- d.escalationCallbackId
      if !now.isBefore(since.plusSeconds(delay.toLong))
    yield target
    active match
      case Some(token) if incident.isEmpty      => enqueue("OPEN", token, d.callbackId)
      case Some(token) if r.escalatedAt.isEmpty => escalate.foreach(target => enqueue("ESCALATED", token, target))
      case None =>
        incident.foreach { token =>
          enqueue("RECOVERED", token, d.callbackId)
          if r.escalatedAt.isDefined then
            d.escalationCallbackId.filterNot(_ == d.callbackId).foreach(target => enqueue("RECOVERED", token, target))
        }
      case _ => ()
    val escalated = escalate.map(_ => r.escalatedAt.map(_.toInstant).getOrElse(now))
    sql"""update alert_rules set checked_at=$now,observed=$value,incident_id=cast(${active.map(_.toString)} as uuid),
      opened_at=$opened,escalated_at=$escalated where id=cast($key as uuid)""".update.apply()
    ()

  def evaluate(now: Instant): IO[Unit] = database.localTx { implicit session =>
    sql"""select * from alert_rules where definition->>'enabled'='true' and (checked_at is null or checked_at<$now)
      order by checked_at nulls first,id limit 50 for update skip locked"""
      .map(row => (rule(row), row.stringOpt("incident_id").map(UUID.fromString)))
      .list
      .apply()
      .foreach((r, id) => check(r, id, now))
  }

  def claim(now: Instant): IO[Option[AlertDispatch]] = database.localTx { implicit session =>
    sql"""update alert_events set status='FAILED' where status='SENDING' and attempts>=3 and available_at<=$now""".update
      .apply()
    sql"""with picked as (
      select e.event_id from alert_events e where e.status in ('PENDING','SENDING') and e.available_at<=$now and e.attempts<3
        and not exists (select 1 from alert_events prior where prior.rule_id=e.rule_id and prior.destination_id=e.destination_id
          and prior.created_at<e.created_at and prior.status in ('PENDING','SENDING'))
      order by e.available_at,e.event_id limit 1 for update of e skip locked)
      update alert_events e set status='SENDING',attempts=attempts+1,available_at=${now.plusSeconds(60)}
      from picked where e.event_id=picked.event_id returning e.*"""
      .map(row => AlertDispatch(event(row), decode[CallbackEndpoint](row.string("endpoint"))))
      .single
      .apply()
  }
  def finish(e: AlertEvent, delivered: Boolean, now: Instant): IO[Unit] = database.localTx { implicit session =>
    val state = if delivered then "DELIVERED" else if e.attempts >= 3 then "FAILED" else "PENDING"
    sql"""update alert_events set status=$state,available_at=${now.plusSeconds(15L * e.attempts)}
      where event_id=cast(${e.message.eventId.toString} as uuid) and attempts=${e.attempts} and status='SENDING'""".update
      .apply()
    ()
  }
