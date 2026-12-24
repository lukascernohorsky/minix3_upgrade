// RUN: %clang -target x86_64-elf64-minix -### -fno-integrated-as -c %s 2>&1 | FileCheck %s --check-prefix=AMD64-AS
// RUN: %clang -target x86_64-elf64-minix -### -nostdlib -static %s 2>&1 | FileCheck %s --check-prefix=AMD64-LD
// RUN: %clang -target i586-elf32-minix -### -fno-integrated-as -c %s 2>&1 | FileCheck %s --check-prefix=I386-AS
// RUN: %clang -target i586-elf32-minix -### -nostdlib -static %s 2>&1 | FileCheck %s --check-prefix=I386-LD
//
// AMD64-AS: "--64"
// AMD64-LD: "-m" "elf_x86_64_minix"
// I386-AS: "--32"
// I386-LD: "-m" "elf_i386_minix"
int ordinary(void) { return 1; }
