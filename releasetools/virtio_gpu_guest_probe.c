/*
 * Optional guest qualification program. Build and run inside MINIX
 * against the real /dev/fb0 service. No kernel/DMA address access.
 */
#include <sys/types.h>
#include <sys/ioctl.h>
#include <sys/ioc_fb.h>
#include <minix/fb.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int main(int argc,char **argv)
{
	struct fb_var_screeninfo v;
	struct fb_fix_screeninfo f;
	uint8_t *pixels,*readback;
	size_t bytes,done;
	ssize_t n;
	int fd;
	if(argc!=2){fprintf(stderr,"usage: %s /dev/fb0\n",argv[0]);return 2;}
	if((fd=open(argv[1],O_RDWR))<0){perror("open");return 1;}
	if(ioctl(fd,FBIOGET_VSCREENINFO,&v)<0){perror("GET_VSCREENINFO");return 1;}
	v.xres=v.xres_virtual=800;v.yres=v.yres_virtual=600;
	v.xoffset=v.yoffset=0;v.bits_per_pixel=32;
	if(ioctl(fd,FBIOPUT_VSCREENINFO,&v)<0 ||
	    ioctl(fd,FBIOGET_VSCREENINFO,&v)<0 ||
	    ioctl(fd,FBIOGET_FSCREENINFO,&f)<0){perror("mode");return 1;}
	if(v.xres!=800 || v.yres!=600 || v.bits_per_pixel!=32 ||
	    f.line_length!=3200 || f.mmio_start || f.mmio_len){
		fprintf(stderr,"unexpected framebuffer geometry/mapping\n");return 1;
	}
	bytes=(size_t)f.line_length*v.yres;
	pixels=malloc(bytes);readback=malloc(bytes);
	if(!pixels || !readback){perror("malloc");return 1;}
	for(size_t i=0;i<bytes;i+=4){
		unsigned band=(i/4%v.xres)/267;
		pixels[i]=band==2?255:0;pixels[i+1]=band==1?255:0;
		pixels[i+2]=band==0?255:0;pixels[i+3]=0;
	}
	for(done=0;done<bytes;done+=(size_t)n){
		n=write(fd,pixels+done,bytes-done);
		if(n<=0){perror("write");return 1;}
	}
	if(lseek(fd,0,SEEK_SET)!=0){perror("lseek");return 1;}
	for(done=0;done<bytes;done+=(size_t)n){
		n=read(fd,readback+done,bytes-done);
		if(n<=0){perror("read");return 1;}
	}
	if(memcmp(readback,pixels,bytes)){fprintf(stderr,"pixel mismatch\n");return 1;}
	if(ioctl(fd,FBIOPAN_DISPLAY,&v)<0){perror("flush");return 1;}
	free(readback);free(pixels);
	if(close(fd)<0){perror("close");return 1;}
	printf("PASS: framebuffer 800x600, exact readback; visually verify red/green/blue bands\n");
	return 0;
}
