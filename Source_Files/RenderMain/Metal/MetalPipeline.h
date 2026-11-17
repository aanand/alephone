//
//  MetalPipeline.h
//  AlephOne
//
//  Created by Aanand Prasad on 07/09/2026.
//

#ifndef MetalPipeline_h
#define MetalPipeline_h

#import <Foundation/NSObject.h>
#import <MetalKit/MetalKit.h>

@class MetalArgumentPair;

@interface MetalPipeline : NSObject

@property (nonatomic, strong) id<MTLDevice> device;
@property (nonatomic, strong) id<MTL4CommandQueue> commandQueue;
@property (nonatomic, strong) id<MTL4CommandBuffer> commandBuffer;
@property (nonatomic, strong) id<MTLLibrary> defaultLibrary;
@property (nonatomic, strong) id<MTL4CommandAllocator> commandAllocator;
@property (nonatomic, strong) id<MTLSharedEvent> sharedEvent;

- (id<MTLRenderPipelineState>) renderPipelineStateWithVertexFunction:(NSString*)vertexFunctionName
													fragmentFunction:(NSString*)fragmentFunctionName
															   label:(NSString*)label
														 pixelFormat:(MTLPixelFormat)pixelFormat;

- (id<MTLFunction>) intersectionFunctionWithName:(NSString*)functionName;

- (id<MTLComputePipelineState>) computePipelineWithFunctionName:(NSString*)functionName
														  label:(NSString*)label;

- (id<MTLComputePipelineState>) computePipelineWithFunction:(id<MTLFunction>)function
									   intersectionFunction:(id<MTLFunction>)intersectionFunction
													  label:(NSString*)label;

- (id<MTLIntersectionFunctionTable>) intersectionFunctionTableForPipelineState:(id<MTLComputePipelineState>)pipelineState
														  intersectionFunction:(id<MTLFunction>)intersectionFunction
																		 label:(NSString*)label;

-(id<MTL4ComputeCommandEncoder>) createComputeCommandEncoderForPipeline:(id<MTLComputePipelineState>)pipelineState
																  label:(NSString*)label;

- (MetalArgumentPair*) argumentPairWithFunction:(id<MTLFunction>)function
									bufferIndex:(NSUInteger)bufferIndex
										  label:(NSString*)label
								   residencySet:(id<MTLResidencySet>)residencySet;

-(MTLSize) getThreadsPerThreadgroupForPipeline:(id<MTLComputePipelineState>)pipelineState;

- (void) begin;
- (void) end;

@end

@interface MetalArgumentPair : NSObject

@property (nonatomic, readonly) id<MTLArgumentEncoder> argumentEncoder;
@property (nonatomic, readonly) id<MTLBuffer> argumentBuffer;

- (instancetype) initWithPipeline:(MetalPipeline*)pipeline
						 function:(id<MTLFunction>)function
					  bufferIndex:(NSUInteger)bufferIndex
							label:(NSString*)label
					 residencySet:(id<MTLResidencySet>)residencySet;

@end

#endif /* MetalPipeline_h */
