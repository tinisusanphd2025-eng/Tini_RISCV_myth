	.file	"gemm.c"
	.option nopic
	.attribute arch, "rv32i2p0"
	.attribute unaligned_access, 0
	.attribute stack_align, 16
	.text
	.align	2
	.globl	_start
	.type	_start, @function
_start:
	li	a5,1
	sw	a5,0(zero)
	li	a4,4
	li	a5,2
	sw	a5,0(a4)
	li	a5,8
	li	a3,3
	sw	a3,0(a5)
	sw	a4,12(zero)
	li	a4,5
	sw	a4,16(zero)
	li	a4,6
	sw	a4,20(zero)
	li	a4,7
	sw	a4,24(zero)
	sw	a5,28(zero)
	li	a7,8
	li	a1,0
	li	t5,24
	li	t4,16
	j	.L2
.L4:
	slli	a4,a4,1
	srai	a5,a5,1
	beq	a5,zero,.L3
.L5:
	andi	a3,a5,1
	beq	a3,zero,.L4
	add	a2,a2,a4
	j	.L4
.L10:
	mv	a2,a5
.L3:
	add	t1,t1,a2
	addi	a6,a6,4
	addi	t3,t3,8
	beq	a6,a7,.L14
.L6:
	lw	a4,0(a6)
	lw	a5,0(t3)
	beq	a5,zero,.L10
	li	a2,0
	j	.L5
.L14:
	add	a5,t6,a0
	sw	t1,0(a5)
	addi	a0,a0,4
	beq	a0,t5,.L7
.L9:
	mv	t3,a0
	mv	a6,a1
	li	t1,0
	j	.L6
.L7:
	addi	a1,a1,8
	addi	a7,a7,8
	beq	a1,t4,.L8
.L2:
	li	a0,16
	addi	t6,a1,16
	j	.L9
.L8:
	j	.L8
	.size	_start, .-_start
	.ident	"GCC: (SiFive GCC 8.3.0-2019.08.0) 8.3.0"
