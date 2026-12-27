#include <machine/minix_bootinfo.h>
#define CHECK(e) do { if (!(e)) return __LINE__; } while (0)
#define P MINIX_AMD64_BOOT_PAGE_SIZE
#define LIMIT MINIX_AMD64_BOOT_ALLOC_LIMIT
int main(void)
{
    struct minix_amd64_boot_module mods[MINIX_AMD64_MAX_MODULES];
    for (int n = 2; n <= MINIX_AMD64_MAX_MODULES; ++n) {
        for (int k = 0; k < n; ++k) {
            for (int i = 0; i < n; ++i) {
                uint64_t start = (uint64_t)(i+1)*P;
                mods[i] = (struct minix_amd64_boot_module){start,start+P};
            }
            CHECK(minix_amd64_services_valid(mods,n,k,n-1));
            CHECK(!minix_amd64_services_valid(mods,n,k,n));
            CHECK(minix_amd64_service_index(-1,n,k) < 0);
            CHECK(minix_amd64_service_index(n-1,n,k) < 0);
            int ordinal = 0;
            for (int i = 0; i < n; ++i)
                if (i != k) CHECK(minix_amd64_service_index(ordinal++,n,k) == i);
        }
    }
    CHECK(!minix_amd64_services_valid(mods,2,-1,1));
    CHECK(!minix_amd64_services_valid(mods,2,2,1));
    CHECK(!minix_amd64_services_valid(mods,21,0,20));
    mods[0].mod_end--;
    mods[1].mod_start--;
    CHECK(!minix_amd64_services_valid(mods,2,1,1));
    mods[1] = (struct minix_amd64_boot_module){LIMIT-P,LIMIT};
    CHECK(minix_amd64_services_valid(mods,2,0,1));
    mods[1].mod_end++;
    CHECK(!minix_amd64_services_valid(mods,2,0,1));
    mods[0] = (struct minix_amd64_boot_module){3*P,4*P};
    mods[1] = (struct minix_amd64_boot_module){P+1,2*P};
    CHECK(!minix_amd64_services_valid(mods,2,0,1));
    return 0;
}
