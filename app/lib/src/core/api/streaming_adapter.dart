import 'package:dio/dio.dart';

import 'streaming_adapter_native.dart'
    if (dart.library.js_interop) 'streaming_adapter_web.dart';

void useStreamingTransport(Dio dio, HttpClientAdapter? adapter) {
  dio.httpClientAdapter =
      adapter ??
      streamingAdapter(dio.httpClientAdapter, Uri.parse(dio.options.baseUrl));
  dio.transformer = _StreamingTransformer(dio.transformer);
}

class _StreamingTransformer extends Transformer {
  _StreamingTransformer(this._delegate);

  final Transformer _delegate;

  @override
  Future<String> transformRequest(RequestOptions options) =>
      _delegate.transformRequest(options);

  @override
  Future<dynamic> transformResponse(
    RequestOptions options,
    ResponseBody responseBody,
  ) {
    // Auth, consent and update interceptors need to read Problem Details
    // for HTTP errors before a streaming endpoint starts its response.
    final decodeProblem =
        options.responseType == ResponseType.stream &&
        !options.validateStatus(responseBody.statusCode);
    return _delegate.transformResponse(
      decodeProblem
          ? options.copyWith(responseType: ResponseType.json)
          : options,
      responseBody,
    );
  }
}
