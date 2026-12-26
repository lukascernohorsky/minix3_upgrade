/* Exercise a destination with exactly the advertised storage under ASan. */
#include <wchar.h>
size_t model_wcslcat(wchar_t *, const wchar_t *, size_t);

int main(void)
{
    wchar_t full[2] = {L'a', L'b'};
    if (model_wcslcat(full, L"cd", 2) != 4) return 1;
    return full[0] != L'a' || full[1] != L'b';
}
