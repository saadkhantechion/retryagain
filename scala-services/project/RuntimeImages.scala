/** Common naming for the independently packaged service modules. */
object RuntimeImages {
  val repository: Option[String] = sys.env.get("DOCKER_REPOSITORY").filter(_.nonEmpty)

  def name(local: String, workload: String): String =
    repository match {
      case None => local
      case Some(_) =>
        val pod = sys.env.getOrElse("POD_NAME", sys.error("POD_NAME is required for ECR"))
        s"qtxl-$pod-fdt-${workload}images"
    }
}
