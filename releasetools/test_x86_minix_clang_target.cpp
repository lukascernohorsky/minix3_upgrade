/* Exercise the actual in-tree Clang target and driver libraries. No
 * compiler jobs are executed; this is not a full Clang binary test. */
#include "clang/Basic/Diagnostic.h"
#include "clang/Basic/DiagnosticOptions.h"
#include "clang/Basic/LangOptions.h"
#include "clang/Basic/MacroBuilder.h"
#include "clang/Basic/TargetInfo.h"
#include "clang/Basic/TargetOptions.h"
#include "clang/Driver/Compilation.h"
#include "clang/Driver/Driver.h"
#include "clang/Driver/Job.h"
#include "llvm/Support/raw_ostream.h"
#include "llvm/Support/Host.h"
#include <cassert>
#include <memory>
#include <string>

static void check(const char *triple, unsigned width, const char *as,
                  const char *emulation)
{
    llvm::IntrusiveRefCntPtr<clang::DiagnosticIDs> ids(new clang::DiagnosticIDs);
    llvm::IntrusiveRefCntPtr<clang::DiagnosticOptions> opts(new clang::DiagnosticOptions);
    clang::DiagnosticsEngine diag(ids, opts.get(), new clang::IgnoringDiagConsumer);
    std::shared_ptr<clang::TargetOptions> target_opts(new clang::TargetOptions);
    target_opts->Triple = triple;
    std::unique_ptr<clang::TargetInfo> target(clang::TargetInfo::CreateTargetInfo(diag, target_opts));
    assert(target && !diag.hasErrorOccurred());
    assert(target->getTriple().getOS() == llvm::Triple::Minix);
    assert(target->getPointerWidth(0) == width && target->getLongWidth() == width);
    assert(target->getIntWidth() == 32 && target->getLongLongWidth() == 64);
    clang::LangOptions lang;
    std::string macros;
    llvm::raw_string_ostream stream(macros);
    clang::MacroBuilder builder(stream);
    target->getTargetDefines(lang, builder);
    stream.flush();
    assert(macros.find("#define __minix 3\n") != std::string::npos);
    assert(macros.find("#define __minix__ 3\n") != std::string::npos);
    assert(macros.find("#define __ELF__ 1\n") != std::string::npos);

    clang::driver::Driver driver("clang", triple, diag);
    driver.setCheckInputsExist(false);
    const char *assemble[] = { "-target", triple, "-###", "-fno-integrated-as",
                               "-c", "ordinary.c" };
    const char *link[] = { "-target", triple, "-###", "-nostdlib", "-static",
                           "ordinary.c" };
    std::unique_ptr<clang::driver::Compilation> a(driver.BuildCompilation(assemble));
    assert(a && !diag.hasErrorOccurred());
    std::string assembly;
    llvm::raw_string_ostream assembly_stream(assembly);
    a->getJobs().Print(assembly_stream, "\n", true);
    assembly_stream.flush();
    assert(assembly.find(as) != std::string::npos);
    std::unique_ptr<clang::driver::Compilation> l(driver.BuildCompilation(link));
    assert(l && !diag.hasErrorOccurred());
    std::string linkage;
    llvm::raw_string_ostream link_stream(linkage);
    l->getJobs().Print(link_stream, "\n", true);
    link_stream.flush();
    assert(linkage.find(emulation) != std::string::npos);
    llvm::outs() << "PASS: actual Clang target and driver plan " << triple
                 << " pointer/long width " << width << '\n';
}

int main()
{
    assert(llvm::sys::getDefaultTargetTriple() == "x86_64-elf64-minix");
    check("x86_64-elf64-minix", 64, "\"--64\"", "\"-m\" \"elf_x86_64_minix\"");
    check("i586-elf32-minix", 32, "\"--32\"", "\"-m\" \"elf_i386_minix\"");
}
