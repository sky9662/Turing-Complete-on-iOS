// SPDX-License-Identifier: GPL-3.0-only
// Independent link-only metadata fixture, no external code or game input.
extern int puts(const char *);
extern int fixture_optional(void) __attribute__((weak_import));
__attribute__((weak)) int fixture_coalesced(void) { return 7; }
int (*volatile fixture_pointer)(const char *)=puts;
int (*volatile fixture_weak_pointer)(void)=fixture_coalesced;
int main(void) {
    int value=fixture_pointer("independent metadata fixture");
    if(fixture_optional)value+=fixture_optional();
    return value+fixture_weak_pointer();
}
