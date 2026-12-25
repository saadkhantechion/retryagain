import zio.*
import zio.json.*
import zio.json.ast.Json
import java.sql.{Connection,PreparedStatement}
import java.time.OffsetDateTime
import java.util.UUID
import scala.util.{Try,Using}
import com.zaxxer.hikari.HikariDataSource
import com.sun.net.httpserver.{HttpExchange,HttpServer}

case class Envelope(contractVersion:String,transactionUUID:UUID,transactionTimestamp:OffsetDateTime,
  transactionServiceName:String,transactionGroupName:String,transactionStatus:String,
  transactionPayload:Option[Json]) derives JsonDecoder:
  def valid = contractVersion=="1.0" && transactionServiceName.nonEmpty && transactionGroupName.nonEmpty &&
    (transactionStatus=="SUCCESS" || (transactionStatus=="FAILED" && transactionPayload.exists(_ != Json.Null)))

object Store:
  def receive(c:Connection,e:Envelope,raw:String):(Int,String) =
    def query[A](s:String,args:Any*)(op:PreparedStatement=>A):A =
      Using.resource(c.prepareStatement(s)) { p =>
        args.zipWithIndex.foreach((v,i)=>p.setObject(i+1,v))
        op(p)
      }
    val service=e.transactionServiceName
    val group=e.transactionGroupName
    val id=e.transactionUUID
    val key=" where service=? and grp=? and id=?"
    c.setAutoCommit(false)
    try
      val result =
        if e.transactionStatus=="SUCCESS" then
          val n=query("update transactions set status='SUCCESS',succeeded_at=coalesce(succeeded_at,?)"+key,
            e.transactionTimestamp,service,group,id)(_.executeUpdate())
          if n==0 then (404,"UNKNOWN")
          else
            query("update retry_management set state='RESOLVED',due=null,revision=revision+1"+key+" and state<>'RESOLVED'",service,group,id)(_.executeUpdate())
            (200,"RESOLVED")
        else
          val n=query("""insert into transactions(service,grp,id,original,occurred_at,status)
            select service,grp,?,cast(? as jsonb),?,'FAILED' from policies where service=? and grp=?
            on conflict do nothing""",id,raw,e.transactionTimestamp,service,group)(_.executeUpdate())
          if n==1 then
            val added=query("""insert into retry_management(service,grp,id,policy_version,state,due)
              select service,grp,?,version,'PENDING',now()+delay_seconds*interval '1 second'
              from policies where service=? and grp=?""",id,service,group)(_.executeUpdate())
            require(added==1)
            (202,"PENDING")
          else
            query("""select t.original=cast(? as jsonb),m.state from transactions t
              join retry_management m using(service,grp,id)"""+key,raw,service,group,id) { p =>
              val r=p.executeQuery()
              if !r.next() then (422,"UNKNOWN_POLICY")
              else if !r.getBoolean(1) then (409,"CONFLICT")
              else (200,r.getString(2))
            }
      c.commit()
      result
    catch
      case ex:Throwable =>
        c.rollback()
        throw ex

object Receiver extends ZIOAppDefault:
  def handle(x:HttpExchange,pool:HikariDataSource):Unit =
    val (code,msg)=Try {
      if x.getRequestURI.getPath=="/health" then (200,"OK")
      else if x.getRequestURI.getPath!="/v1/transactions" || x.getRequestMethod!="POST" then (404,"UNKNOWN")
      else
        val bytes=x.getRequestBody.readNBytes(1048577)
        if bytes.length>1048576 then (413,"TOO_LARGE")
        else
          val raw=new String(bytes,"UTF-8")
          raw.fromJson[Envelope] match
            case Right(e) if e.valid => Using.resource(pool.getConnection)(c=>Store.receive(c,e,raw))
            case _ => (400,"INVALID")
    }.getOrElse((500,"ERROR"))
    try
      x.sendResponseHeaders(code,msg.length.toLong)
      x.getResponseBody.write(msg.getBytes("UTF-8"))
    finally x.close()

  def run = ZIO.scoped {
    for
      pool <- ZIO.fromAutoCloseable(ZIO.attemptBlocking {
        val p=new HikariDataSource()
        p.setJdbcUrl("jdbc:postgresql://db/postgres")
        p.setUsername("postgres")
        p.setPassword(scala.sys.env("POSTGRES_PASSWORD"))
        p.setMaximumPoolSize(8)
        p
      })
      _ <- ZIO.attemptBlocking {
        org.flywaydb.core.Flyway.configure().dataSource(pool)
          .locations("classpath:db/migration","classpath:local").cleanDisabled(true).load().migrate()
      }
      workers <- ZIO.fromAutoCloseable(ZIO.attempt(java.util.concurrent.Executors.newFixedThreadPool(8)))
      _ <- ZIO.acquireRelease(ZIO.attempt {
        val s=HttpServer.create(new java.net.InetSocketAddress(8080),64)
        s.setExecutor(workers)
        s.createContext("/",(x:HttpExchange)=>handle(x,pool))
        s.start()
        s
      })(s=>ZIO.succeed(s.stop(1)))
      _ <- ZIO.never
    yield ()
  }