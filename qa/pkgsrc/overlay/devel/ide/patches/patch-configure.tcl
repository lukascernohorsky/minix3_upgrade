Recognize native Minix for the util.h/pthread build path; qualification is required.

--- configure.tcl.orig
+++ configure.tcl
@@ -33,7 +33,7 @@
 switch -- $os {
     FreeBSD {set platformFlags -DIDE_LIBUTIL_H; set platformLibs "-pthread -lutil"}
     Linux {set platformFlags "-DIDE_PTY_H -D_DEFAULT_SOURCE=1"; set platformLibs "-pthread -lutil"}
-    NetBSD - OpenBSD - DragonFly {set platformLibs "-pthread -lutil"}
+    Minix - MINIX - NetBSD - OpenBSD - DragonFly {set platformLibs "-pthread -lutil"}
     Darwin {set platformLibs -pthread}
     "Windows NT" {set suffix .exe; set platformSources src/process_windows.c; set platformLibs -lbcrypt}
     default {error "Native make platform not yet supported: $os"}
