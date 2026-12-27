import smithy4s.codegen.Smithy4sCodegenPlugin

enablePlugins(Smithy4sCodegenPlugin)

libraryDependencies += "com.disneystreaming.smithy4s" %% "smithy4s-core" % smithy4sVersion.value

// This module contains only generated Smithy4s code.
coverageEnabled := false
