// RUN: %clang_cc1 -triple x86_64-elf64-minix -E -dM %s | FileCheck %s --check-prefix=AMD64
// RUN: %clang_cc1 -triple i586-elf32-minix -E -dM %s | FileCheck %s --check-prefix=I386
//
// AMD64-DAG: #define __minix 3
// AMD64-DAG: #define __minix__ 3
// AMD64-DAG: #define __ELF__ 1
// AMD64-DAG: #define __LP64__ 1
// AMD64-DAG: #define __SIZEOF_POINTER__ 8
// I386-DAG: #define __minix 3
// I386-DAG: #define __ELF__ 1
// I386-DAG: #define __SIZEOF_POINTER__ 4
