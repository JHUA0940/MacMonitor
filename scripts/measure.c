// Development-only sampler. This program is never bundled with MacMonitor.
#include <errno.h>
#include <libproc.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/proc_info.h>
#include <sys/resource.h>
#include <time.h>

int main(int argc, char **argv) {
    if (argc != 3) {
        fprintf(stderr, "Usage: measure pid seconds\n");
        return 2;
    }
    int pid = atoi(argv[1]);
    int seconds = atoi(argv[2]);
    if (pid <= 0 || seconds <= 0) return 2;
    puts("uptime_s,cpu_pct,rss_bytes,footprint_bytes,virtual_bytes,threads,interrupt_wakes,idle_wakes,read_bytes,write_bytes");
    uint64_t old_time = 0;
    double old_wall = 0;
    for (int index = 0; index <= seconds; index++) {
        struct rusage_info_v4 usage = {0};
        struct proc_taskinfo task = {0};
        if (proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&usage) != 0 ||
            proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, sizeof(task)) != sizeof(task)) {
            fprintf(stderr, "Unable to sample PID %d (errno %d)\n", pid, errno);
            return 1;
        }
        double wall = (double)clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1.0e9;
        uint64_t cpu_time = usage.ri_user_time + usage.ri_system_time;
        double pct = index == 0 ? 0 : (double)(cpu_time - old_time) / (wall - old_wall) / 1.0e7;
        printf("%.6f,%.6f,%llu,%llu,%llu,%d,%llu,%llu,%llu,%llu\n",
               wall, pct, task.pti_resident_size, usage.ri_phys_footprint, task.pti_virtual_size,
               task.pti_threadnum, usage.ri_interrupt_wkups, usage.ri_pkg_idle_wkups,
               usage.ri_diskio_bytesread, usage.ri_diskio_byteswritten);
        fflush(stdout);
        old_time = cpu_time;
        old_wall = wall;
        if (index < seconds) nanosleep(&(struct timespec){.tv_sec = 1}, NULL);
    }
    return 0;
}
