/* Ordinary installed static Tcl API consumer, using no system Tcl paths. */
#include <stdio.h>
#include <string.h>
#include <tcl.h>

int main(int argc, char **argv)
{
    Tcl_Interp *interp;
    int ok;
    if (argc != 2)
        return 2;
    Tcl_FindExecutable(argv[0]);
    interp = Tcl_CreateInterp();
    ok = Tcl_Init(interp) == TCL_OK &&
        Tcl_Eval(interp, "info patchlevel") == TCL_OK &&
        strcmp(Tcl_GetStringResult(interp), "8.6.18") == 0 &&
        Tcl_Eval(interp, "info library") == TCL_OK &&
        strcmp(Tcl_GetStringResult(interp), argv[1]) == 0 &&
        Tcl_Eval(interp, "expr {20 + 22}") == TCL_OK &&
        strcmp(Tcl_GetStringResult(interp), "42") == 0;
    if (!ok)
        fprintf(stderr, "Tcl SDK smoke failed: %s\n", Tcl_GetStringResult(interp));
    Tcl_DeleteInterp(interp);
    Tcl_Finalize();
    if (ok)
        puts("TCL_CORE_SDK_OK 8.6.18");
    return ok ? 0 : 1;
}
