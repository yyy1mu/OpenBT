#define query_watch standalone_query_watch
#include "../query_watch.c"
#undef query_watch

void query_watch(unsigned scenario,unsigned test,const unsigned *io,const unsigned *runs)
{
    assert(scenario==test && !obc_boot());
    unsigned stopped_io=0, last=(test==11 || test==12)?212:214;
    for(unsigned seq=1;seq<=last;seq++){
        for(unsigned i=0;i<OBC_WIRE_MAX && !link.pending;i++){
            int c=getchar();assert(c!=EOF);
            byte=(uint8_t)c;avail=1;
            assert(!obc_service() && !avail);
        }
        assert(link.pending && link.query.executed==seq && !filled);
        if(seq==212){erased();assert(*runs==1);stopped_io=*io;}
        while(link.pending){size_t left=link.pending;assert(!obc_service() && link.pending<left);}
        if(seq>=213)assert(*io==stopped_io && *runs==1);
        assert(fwrite(out,1,filled,stdout)==filled && !fflush(stdout));
        filled=0;
    }
}
