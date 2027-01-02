/* Exercise only ordinary fixed-width ACPI identifier normalization. */
#include "tables/tbfind.c"

int main(void)
{
    static const char *const values[] = {
        "", "A", "APIC", "OEM123", "TABLE123", "TABLE12345"
    };
    static const unsigned widths[] = {
        ACPI_NAME_SIZE, ACPI_OEM_ID_SIZE, ACPI_OEM_TABLE_ID_SIZE
    };
    unsigned i, j, k;

    for (i = 0; i < sizeof(widths) / sizeof(widths[0]); ++i) {
        for (j = 0; j < sizeof(values) / sizeof(values[0]); ++j) {
            char field[ACPI_OEM_TABLE_ID_SIZE + 2];
            unsigned n = 0;
            while (values[j][n]) ++n;
            ACPI_MEMSET(field, 0x5a, sizeof(field));
            AcpiTbCopyFixedId(field + 1, values[j], widths[i]);
            if (field[0] != 0x5a || field[widths[i] + 1] != 0x5a)
                return 1;
            for (k = 0; k < widths[i]; ++k)
                if (field[k + 1] != (k < n ? values[j][k] : '\0'))
                    return 2;
        }
    }
    return 0;
}
