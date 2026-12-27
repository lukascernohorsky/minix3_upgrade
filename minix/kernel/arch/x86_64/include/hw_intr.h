#ifndef MINIX_AMD64_HW_INTR_H
#define MINIX_AMD64_HW_INTR_H
void irq_handle(int);
void hw_intr_mask(int);
void hw_intr_unmask(int);
void hw_intr_ack(int);
void hw_intr_disable_all(void);
/* The 8259 needs no per-line routing changes. */
#define hw_intr_used(irq) ((void)(irq))
#define hw_intr_not_used(irq) ((void)(irq))
#endif
