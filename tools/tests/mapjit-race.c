/* B-03: the hole hb_remap_jit (Wine 0008) opens between munmap and the MAP_JIT mmap, and what its fallback does
 * when another thread's allocation lands in it. Threads map, fill, check and unmap in a loop while the main thread
 * remaps a region the way hb_remap_jit does.  usage: mapjit-race old|new [seconds]
 *   old: fallback = mmap(MAP_FIXED), as before B-03.  new: fallback = mach_vm_map(VM_FLAGS_FIXED), which fails if
 *   the range is taken (what anon_mmap_tryfixed does); the real code then stops the process.
 * Prints how often the hole was taken, and how many foreign mappings were overwritten (must be 0 for new).
 * build: cc -O2 -o mapjit-race mapjit-race.c */
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>

#define SIZE (4u << 20)
static atomic_int stop;
static atomic_long corrupt, allocs;

static void *hammer( void *arg )
{
    unsigned long tag = (unsigned long)arg * 0x9e3779b97f4a7c15ul | 1;
    while (!stop)
    {
        unsigned long *p = mmap( NULL, SIZE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0 );
        if (p == MAP_FAILED) continue;
        for (size_t i = 0; i < SIZE / sizeof(*p); i += 2048) p[i] = tag;
        for (volatile int spin = 0; spin < 2000; spin++) ;
        for (size_t i = 0; i < SIZE / sizeof(*p); i += 2048) if (p[i] != tag) { corrupt++; break; }
        munmap( p, SIZE );
        allocs++;
    }
    return NULL;
}

int main( int argc, char **argv )
{
    int new_way = argc > 1 && !strcmp( argv[1], "new" ), secs = argc > 2 ? atoi( argv[2] ) : 10;
    long remaps = 0, taken = 0, restored = 0, refused = 0;
    pthread_t t[6];
    for (long i = 0; i < 6; i++) pthread_create( &t[i], NULL, hammer, (void *)(i + 1) );
    time_t end = time( NULL ) + secs;
    while (time( NULL ) < end)
    {
        /* a "view" inside a reservation, like Wine's reserved areas */
        char *area = mmap( NULL, 3 * SIZE, PROT_NONE, MAP_PRIVATE | MAP_ANON, -1, 0 ), *base = area + SIZE, *ptr;
        if (area == MAP_FAILED) continue;
        mprotect( base, SIZE, PROT_READ | PROT_WRITE );
        munmap( base, SIZE );
        ptr = mmap( base, SIZE, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_PRIVATE | MAP_ANON | MAP_JIT, -1, 0 );
        remaps++;
        if (ptr != base)
        {
            taken++;
            if (ptr != MAP_FAILED) munmap( ptr, SIZE );
            if (!new_way)
            {
                /* this replaces whatever took the hole; leave the middle to its new owner afterwards */
                if (mmap( base, SIZE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | MAP_FIXED, -1, 0 ) != MAP_FAILED) restored++;
                munmap( area, SIZE ); munmap( base + SIZE, SIZE ); continue;
            }
            else
            {
                mach_vm_address_t a = (mach_vm_address_t)base;
                if (!mach_vm_map( mach_task_self(), &a, SIZE, 0, VM_FLAGS_FIXED, MEMORY_OBJECT_NULL, 0, 0,
                                  VM_PROT_READ | VM_PROT_WRITE, VM_PROT_ALL, VM_INHERIT_COPY )) restored++;
                else { refused++; munmap( area, SIZE ); munmap( base + SIZE, SIZE ); continue; } /* real code aborts here */
            }
        }
        munmap( area, 3 * SIZE );
    }
    stop = 1;
    for (int i = 0; i < 6; i++) pthread_join( t[i], NULL );
    printf( "%s: %ld remaps, hole taken %ld times (fallback mapped %ld, refused %ld); other threads: %ld allocations, %ld overwritten\n",
            new_way ? "new" : "old", remaps, taken, restored, refused, (long)allocs, (long)corrupt );
    return new_way && corrupt;
}
