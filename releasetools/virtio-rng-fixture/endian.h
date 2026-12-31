#include <stdint.h>
static inline uint32_t be32dec(const void *p) {
	const uint8_t *b=p;
	return (uint32_t)b[0]<<24 | (uint32_t)b[1]<<16 | (uint32_t)b[2]<<8 | b[3];
}
static inline uint64_t be64dec(const void *p) {
	const uint8_t *b=p;
	return (uint64_t)be32dec(b)<<32 | be32dec(b+4);
}
static inline void be32enc(void *p,uint32_t v) {
	uint8_t *b=p;
	for(unsigned i=0;i<4;i++) b[i]=(uint8_t)(v>>(24-8*i));
}
static inline void be64enc(void *p,uint64_t v) {
	uint8_t *b=p;
	be32enc(b,(uint32_t)(v>>32)); be32enc(b+4,(uint32_t)v);
}
